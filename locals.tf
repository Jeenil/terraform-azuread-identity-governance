###   Local Variable - Identity Governance Source Variable transformation
############################################################################
locals {

  # Flat map of all access packages keyed by "catalog-package".
  # Used as the base for resource resolution and filter assembly below.
  _packages_flat = {
    for pair in flatten([
      for catalog in var.entitlement_catalogs : [
        for pkg in catalog.access_packages : {
          key     = "${catalog.display_name}-${pkg.display_name}"
          catalog = catalog.display_name
          pkg     = pkg
        }
      ]
    ]) : pair.key => pair
  }

  # Every teams_resources entry across all packages, name or object ID.
  _teams_all = distinct(flatten([
    for catalog in var.entitlement_catalogs : [
      for package in catalog.access_packages : package.teams_resources
    ]
  ]))

  # An entry that is already an object ID is used as-is and skips the lookup. Two Teams
  # can share a display name, and the $filter in data.tf cannot tell them apart it takes
  # value[0] — so naming the group by ID is the only way to pin the right one.
  _teams_is_id = {
    for t in local._teams_all : t => can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", t))
  }

  # ── Resource list resolution ────────────────────────────────────────────────
  # If resources is non-empty use it directly (escape hatch).
  # Otherwise build from group_resources, teams_resources, sharepoint_resources.
  # All resolved resources inherit the package-level access_type.
  _resolved_resources = {
    for key, pair in local._packages_flat :
    key => length(pair.pkg.resources) > 0 ? pair.pkg.resources : concat(
      [for g in pair.pkg.group_resources : {
        display_name           = g
        resource_origin_system = "AadGroup"
        resource_origin_id     = data.azuread_group.groups[g].object_id
        access_type            = pair.pkg.access_type
      }],
      [for t in pair.pkg.teams_resources : {
        display_name           = t
        resource_origin_system = "AadGroup"
        resource_origin_id     = local._teams_is_id[t] ? t : data.msgraph_resource.teams_groups[t].output.id
        access_type            = pair.pkg.access_type
      }],
      [for s in pair.pkg.sharepoint_resources : {
        display_name           = s
        resource_origin_system = "SharePointOnline"
        # A "site/subsite" path onboards the site collection. Entitlement Management rejects a
        # subsite URL as a catalog resource, but lists the subsite's permission groups as roles of the
        # site collection resource.
        resource_origin_id = "${trimsuffix(pair.pkg.sharepoint_base_url, "/")}/${split("/", trimsuffix(s, "/"))[0]}"
        access_type        = coalesce(pair.pkg.sharepoint_access_type, pair.pkg.access_type)
      }]
    )
  }

  # ── OData filter assembly ───────────────────────────────────────────────────
  # If raw filter is set, pass it through unchanged — structured fields are ignored.
  # Otherwise build the filter from dept_code, dept_name, exclude_title_prefixes,
  # and include_title_prefixes. Null when auto_assignment_policy is not set.
  _resolved_filter = {
    for key, pair in local._packages_flat :
    key => pair.pkg.auto_assignment_policy == null ? null : (
      pair.pkg.auto_assignment_policy.filter != null
      ? pair.pkg.auto_assignment_policy.filter
      : join(" and ", compact([

        # dept match — dept_code and dept_name OR'd together, wrapped in parens
        length(compact([
          pair.pkg.auto_assignment_policy.dept_code != null ? "(user.extensionAttribute1 -eq \"${pair.pkg.auto_assignment_policy.dept_code}\")" : "",
          pair.pkg.auto_assignment_policy.dept_name != null ? "(user.department -eq \"${pair.pkg.auto_assignment_policy.dept_name}\")" : "",
        ])) > 0
        ? "(${join(" or ", compact([
          pair.pkg.auto_assignment_policy.dept_code != null ? "(user.extensionAttribute1 -eq \"${pair.pkg.auto_assignment_policy.dept_code}\")" : "",
          pair.pkg.auto_assignment_policy.dept_name != null ? "(user.department -eq \"${pair.pkg.auto_assignment_policy.dept_name}\")" : "",
        ]))})"
        : null,

        # exclude_title_prefixes — AND'd NOT conditions (member package pattern)
        length(pair.pkg.auto_assignment_policy.exclude_title_prefixes) > 0
        ? join(" and ", [
          for prefix in pair.pkg.auto_assignment_policy.exclude_title_prefixes :
          "(not (user.jobTitle -startsWith \"${prefix}\"))"
        ])
        : null,

        # include_title_prefixes — OR'd together, wrapped in parens (owner package pattern)
        length(pair.pkg.auto_assignment_policy.include_title_prefixes) > 0
        ? "(${join(" or ", [
          for prefix in pair.pkg.auto_assignment_policy.include_title_prefixes :
          "(user.jobTitle -startsWith \"${prefix}\")"
        ])})"
        : null,

      ]))
    )
  }

  # ── Upstream locals — updated to use resolved resources and filter ──────────

  entitlement-catalogs = flatten([
    for catalog in var.entitlement_catalogs : catalog
  ])

  # Resolves to the Entra catalog ID regardless of whether this state created it or looked it up.
  catalog_ids = {
    for catalog in local.entitlement-catalogs : catalog.display_name =>
    catalog.create_catalog
    ? azuread_access_package_catalog.entitlement-catalogs[catalog.display_name].id
    : data.azuread_access_package_catalog.existing[catalog.display_name].id
  }

  access-packages = flatten([
    for catalog in var.entitlement_catalogs : [
      for ap in catalog.access_packages : merge(ap, {
        catalog_key = catalog.display_name
        key         = "${catalog.display_name}-${ap.display_name}"
        auto_assignment_policy = ap.auto_assignment_policy == null ? null : merge(ap.auto_assignment_policy, {
          filter = local._resolved_filter["${catalog.display_name}-${ap.display_name}"]
        })
      })
    ]
  ])

  # ── Auto-assignment policy instances ────────────────────────────────────────
  # One entry per policy msgraph_resource.auto-assignment-policies manages, keyed by that
  # resource's state address. An access package may carry several: Entra caps a single policy's
  # membershipRule at 3,072 characters, so a population that does not fit one rule is split across
  # policies whose union is the package's assigned population. See the note on
  # additional_auto_assignment_policies in variables.tf — the rules must not overlap.
  #
  # The primary policy keeps the bare package key and the unsuffixed displayName it has always had.
  # That is the point of the "additional_" shape rather than one combined list: a package that only
  # sets auto_assignment_policy — every package written before this existed — re-keys to exactly
  # what is already in state and plans as a no-op.
  auto-assignment-policy-instances = merge(concat(
    [{
      for ap in local.access-packages : ap.key => {
        package_key  = ap.key
        display_name = "${ap.display_name}-auto-assignment-policy"
        description  = ap.description
        policy       = ap.auto_assignment_policy
      }
      if ap.auto_assignment_policy != null
    }],
    [
      for ap in local.access-packages : {
        for extra in ap.additional_auto_assignment_policies :
        "${ap.key}-${extra.name}" => {
          package_key  = ap.key
          display_name = "${ap.display_name}-auto-assignment-policy-${extra.name}"
          description  = ap.description
          policy       = extra
        }
      }
    ]
  )...)

  # Flat list of one-off direct user assignments, one object per (package, user).
  # Drives null_resource.direct-assignments, which AdminAdds each user to the package
  # and AdminRemoves them when the entry is dropped from the config.
  direct-assignments = flatten([
    for catalog in var.entitlement_catalogs : [
      for ap in catalog.access_packages : [
        for upn in ap.direct_assignments : {
          key                 = "${catalog.display_name}-${ap.display_name}-${upn}"
          access_package_key  = "${catalog.display_name}-${ap.display_name}"
          user_principal_name = upn
        }
      ]
      if contains(keys(local._packages_flat), "${catalog.display_name}-${ap.display_name}")
    ]
  ])

  resources = flatten([
    for catalog in var.entitlement_catalogs : [
      for ap in catalog.access_packages : [
        for resource in local._resolved_resources["${catalog.display_name}-${ap.display_name}"] : merge(resource, {
          catalog_key                             = catalog.display_name
          access_package_key                      = "${catalog.display_name}-${ap.display_name}"
          access_package_resource_association_key = "${catalog.display_name}-${ap.display_name}-${resource.display_name != null ? resource.display_name : "${resource.resource_origin_system}-${resource.resource_origin_id}-${resource.access_type}"}"
          catalog_resource_association_key        = "${catalog.display_name}-${resource.display_name != null ? resource.display_name : "${resource.resource_origin_system}-${resource.resource_origin_id}-${resource.access_type}"}"
        })
      ]
    ]
  ])

  resource-catalog-associations-filtered = [
    for resource in values(zipmap(local.resources[*].catalog_resource_association_key, local.resources)) : resource
    if resource.resource_origin_system != "SharePointOnline"
  ]

  sharepoint-catalog-associations-filtered = [
    for resource in values(zipmap(local.resources[*].catalog_resource_association_key, local.resources)) : resource
    if resource.resource_origin_system == "SharePointOnline"
  ]

  _dynamic_teams_groups = {
    for name, group in data.msgraph_resource.teams_groups :
    name => tostring(group.output.membership_rule)
    if tostring(group.output.membership_rule_processing_state) == "On"
  }

  # Intermediate: filtered role list per SharePoint resource key before the [0] guard below.
  # Without this split, an empty match (e.g. access_type drift or missing permission group)
  # would panic with a cryptic index-out-of-range instead of a readable message.
  # Example: if access_type = "Owner" but the site has no "AccountManagers Owners" group,
  # the guard fires: "No SharePoint role ending with ' owners' found for access package
  # 'onboarding-access-package-department-X'. Check access_type and that the site's
  # permission groups exist."
  # SharePoint permission group name suffix per access_type.
  _sp_role_suffix = {
    Member  = " members"
    Owner   = " owners"
    Visitor = " visitors"
  }

  # The last path segment of display_name names the site whose permission group is wanted. A
  # site collection lists the groups of all its subsites as roles ("Human Resources Visitors"
  # next to "LogixHealth-India Visitors"), so the role must be matched by site name as well as
  # by suffix. Names are compared lowercase without spaces: the URL says "HumanResources", the
  # role says "Human Resources".
  _sp_role_site = {
    for key, resource in { for r in local.resources : r.access_package_resource_association_key => r if r.resource_origin_system == "SharePointOnline" } :
    key => resource.display_name == null ? "" : lower(replace(reverse(split("/", trimsuffix(resource.display_name, "/")))[0], " ", ""))
  }

  _sp_is_subsite = {
    for key, resource in { for r in local.resources : r.access_package_resource_association_key => r if r.resource_origin_system == "SharePointOnline" } :
    key => resource.display_name != null && length(split("/", trimsuffix(resource.display_name, "/"))) > 1
  }

  # A subsite only accepts a role named after it. A plain site prefers the role named after it
  # and falls back to the first role with the suffix, as before.
  _sp_filtered_roles = {
    for key, resource in { for r in local.resources : r.access_package_resource_association_key => r if r.resource_origin_system == "SharePointOnline" } :
    key => (
      length([
        for role in data.msgraph_resource.sharepoint_catalog_resource_roles[key].output.all.value :
        role if lower(replace(tostring(role["displayName"]), " ", "")) == "${local._sp_role_site[key]}${trimspace(local._sp_role_suffix[resource.access_type])}"
        ]) > 0 ? [
        for role in data.msgraph_resource.sharepoint_catalog_resource_roles[key].output.all.value :
        role if lower(replace(tostring(role["displayName"]), " ", "")) == "${local._sp_role_site[key]}${trimspace(local._sp_role_suffix[resource.access_type])}"
        ] : local._sp_is_subsite[key] ? [] : [
        for role in data.msgraph_resource.sharepoint_catalog_resource_roles[key].output.all.value :
        role if endswith(lower(tostring(role["displayName"])), local._sp_role_suffix[resource.access_type])
      ]
    )
  }

  # Pick the correct SP permission group role for each access package association.
  # Filters the full role list returned by the data source by matching the display name
  # suffix — "Owners" for owner packages, "Members" for member packages.
  # This avoids hardcoding originId values and works regardless of role list ordering.
  _sp_selected_role = {
    for key, resource in { for r in local.resources : r.access_package_resource_association_key => r if r.resource_origin_system == "SharePointOnline" } :
    key => length(local._sp_filtered_roles[key]) > 0 ? local._sp_filtered_roles[key][0] : tobool(
      "No SharePoint role ending with '${local._sp_role_suffix[resource.access_type]}' found for access package '${key}'. Check access_type and that the site's permission groups exist."
    )
  }
}
