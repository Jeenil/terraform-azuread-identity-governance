###   Input variables
########################
variable "connected_organizations" {
  description = "A list of connected organizations to be used in Access Package policies"
  type = list(object({
    display_name = string            # Name of the Connected Organization.
    description  = optional(string)  # Description of the Connected Organization.
    identity_sources = list(object({ # A list of identity sources for the connected organization.
      tenantid     = string          # The Azure AD tenant ID of the identity source. 
      display_name = string          # Display name for the identity source.
    }))
    state = optional(string, "configured") # State of the connected organization. Either "configured" or "proposed". Defaults to "configured".
  }))
  default = []
}

variable "entitlement_catalogs" {
  description = "A nested list of objects describing Access Packages, it's parent Catalogs, Assignment Policies and associated resources"
  type = list(object({                         # List of Entitlement Catalogs, one object for each catalog
    display_name       = string                # Name of the Entitlement Catalog
    description        = optional(string)      # Description of the Entitlement Catalog
    externally_visible = optional(bool, false) # If the Entitlement Catalog should be visible outside of the Azure Tenant. true, false. Defaults to "false"
    published          = optional(bool, true)  # If the Access Packages in this catalog are available for management. true, false. Defaults to "true"
    create_catalog     = optional(bool, true)  # When false, look up an existing catalog by display_name instead of creating one. Use when multiple states share one catalog.

    access_packages = list(object({
      display_name      = string                # Name of the Access Package
      description       = optional(string)      # Description of the Access Package
      hidden            = optional(bool, false) # If the Access Package should be hidden from the requestor
      duration_in_days  = optional(number)      # How many days the assignment is valid for. Conflicts with "expiration_date"
      expiration_date   = optional(string)      # The date that this assignment expires, in RFC3339 format. Conflicts with "duration_in_days"
      extension_enabled = optional(bool, true)  # Whether users will be able to request extension before it expires. true, false. Defaults to true
      requests_accepted = optional(bool, true)  # Whether to accept requests using this policy. When false, no new requests can be made using this policy. true, false. Defaults to true
      scope_type        = optional(string)      # Deprecated! Use the setting in requestor_settings.scope_type. Specifies the scopes of the requestors. AllConfiguredConnectedOrganizationSubjects, AllExistingConnectedOrganizationSubjects, AllExistingDirectoryMemberUsers, AllExistingDirectorySubjects, AllExternalSubjects, NoSubjects, SpecificConnectedOrganizationSubjects, or SpecificDirectorySubjects Defaults to "AllExistingDirectoryMemberUsers".

      # Specified requestor requires scope_type SpecificDirectorySubjects or SpecificConnectedOrganizationSubjects. Defaults to SpecificDirectorySubjects.
      requestor_settings = optional(object({                                    # A block specifying the users who are allowed to request on this policy
        requests_accepted = optional(bool)                                      # Whether to accept requests using this policy. When false, no new requests can be made using this policy.
        scope_type        = optional(string, "AllExistingDirectoryMemberUsers") # A Specifies the scope of the requestors. Valid values are AllConfiguredConnectedOrganizationSubjects, AllExistingConnectedOrganizationSubjects, AllExistingDirectoryMemberUsers, AllExistingDirectorySubjects, AllExternalSubjects, NoSubjects, SpecificConnectedOrganizationSubjects, or SpecificDirectorySubjects.

        requestor = optional(object({
          subject_type               = string           # Specifies the type of users. Valid values are singleUser, groupMembers, connectedOrganizationMembers, requestorManager, internalSponsors or externalSponsors
          object_id                  = optional(string) # The ID of the subject
          connected_organization_key = optional(string) # The key of the connected organization, required if you want to match connected organization created in this module.
        }))
        }),
        {
          scope_type = "AllExistingDirectoryMemberUsers" # Defaults the requestor_settings value to use AllExistingDirectoryMemberUsers.
        }
      )

      approval_required                   = optional(bool, true)  # Whether an approval is required. true, false. Defaults to true
      approval_required_for_extension     = optional(bool, false) # Whether approval is required to grant extension. Same approval settings used to approve initial access will apply. true, false. Defaults to false
      requestor_justification_required    = optional(bool, false) # Whether a requestor is required to provide a justification to request an access package. true, false. Defaults to false
      approval_timeout_in_days            = optional(number, 14)  # Maximum number of days within which a request most be approved. Defaults to 14
      approver_justification_required     = optional(bool, false) # Whether an approver must provide a justification for their decision. Defaults to "false"
      alternative_approval_enabled        = optional(bool, false) # Whether alternative approvers are enabled. Defaults to false
      enable_alternative_approval_in_days = optional(number)      # Number of days before the request is forwarded to alternative approvers

      primary_approvers = optional(list(object({ # A list of objects, with one object for each Primary Approver
        subject_type = string                    # Specifies the type of user. singleUser, groupMembers, connectedOrganizationMembers, requestorManager, internalSponsors, or externalSponsors
        object_id    = string                    # Object ID of the Primary Approver
        backup       = optional(bool, false)     # For a user in an approval stage, this property indicates whether the user is a backup fallback appover
      })))

      alternative_approvers = optional(list(object({
        subject_type = string                # Type of approver. "singleUser", "groupMembers", "connectedOrganizationMembers", "requestorManager", "internalSponsors", "externalSponsors"
        object_id    = string                # Object ID of the Primary Approver
        backup       = optional(bool, false) # For a user in an approval stage, this property indicates whether the user is a backup fallback appover
      })))

      assignment_review_settings = optional(object({
        enabled                         = optional(bool, true)             # Whether the assignment should be enabled or not. Defaults to true
        review_frequency                = optional(string, "annual")       # How ofter reviews should happen. weekly, monthly, quarterly, halfyearly, annual. Defaults to annual
        duration_in_days                = optional(number, 14)             # How many days each occurrence of the access review series will run. Defaults to 14
        review_type                     = optional(string, "Self")         # Self review or specify reviewers. "Self", "Reviewers". Defaults to "self"
        access_review_timeout_behavior  = optional(string, "removeAccess") # What happens if access review times out. "keepAccess", "removeAccess", "acceptAccessRecommendation". Defaults to "removeAccess"
        approver_justification_required = optional(bool, false)            # Whether a reviewer needs to provide a justification for their decision

        reviewers = list(object({              # List of reviewers. One object per reviewer
          subject_type = string                # Type of reviewer. "singleUser", "groupMembers", "connectedOrganizationMembers", "requestorManager", "internalSponsors", "externalSponsors"
          object_id    = string                # Object ID of the reviewer
          backup       = optional(bool, false) # Indicates whether the user is a backup approver or not. "true", "false". Defaults to "false".
        }))
      }))

      question = optional(list(object({      # A list of questions. One object per question
        required     = optional(bool, false) # Whether this question is requried. true, false. Defaults to false
        sequence     = number                # The sequence number of this question
        default_text = string                # The default text of this question

        choice = optional(list(object({   # List of choices for multiple choice. One object per choice
          default_text = string           # The default text of this question choice
          actual_value = optional(string) # The actual value of this choice. Defaults to default_text value
        })))
      })))

      group_resources        = optional(list(string), []) # Entra ID security/M365 group display names :resolved to object IDs via data source
      teams_resources        = optional(list(string), []) # Teams team display names :resolved to the backing M365 group object IDs via data source. An entry that is already an object ID is used as-is :use that form when two Teams share a display name
      sharepoint_resources   = optional(list(string), []) # SharePoint site path suffixes e.g. "BrandDesigns" for /sites/BrandDesigns, or "Site/Subsite" for a subsite group :requires sharepoint_base_url
      sharepoint_base_url    = optional(string, "")       # Base SharePoint URL e.g. "https://contoso.sharepoint.com/sites" :required when sharepoint_resources is non-empty
      access_type            = optional(string, "Member") # Role granted on all resolved resources in this package. "Member" or "Owner". Defaults to "Member"
      sharepoint_access_type = optional(string)           # Role granted on SharePoint resources only: "Member", "Owner" or "Visitor". Defaults to access_type

      # Directly assign specific users to this package via an AdminAdd assignment request.
      # Use for one-off grants the auto_assignment_policy OData filter does not cover (the
      # policy handles the dept-wide population; this handles the exceptions). Each entry is a
      # user principal name (e.g. "jane.doe@contoso.com"), resolved to an object ID and assigned
      # through the package's request-based assignment policy. Removing a user from the list
      # revokes their assignment (AdminRemove). Defaults to no direct assignments.
      direct_assignments = optional(list(string), [])

      auto_assignment_policy = optional(object({
        filter                      = optional(string)           # Raw OData :if set, all structured fields below are ignored
        dept_code                   = optional(string)           # extensionAttribute1 value e.g. "441000" :ignored if filter is set
        dept_name                   = optional(string)           # Department display name e.g. "Engineering" :ignored if filter is set
        exclude_title_prefixes      = optional(list(string), []) # jobTitle -startsWith values to EXCLUDE :ignored if filter is set (member package pattern)
        include_title_prefixes      = optional(list(string), []) # jobTitle -startsWith values to INCLUDE :ignored if filter is set (owner package pattern)
        remove_when_target_leaves   = optional(bool, true)       # Revoke access when the user no longer matches the filter. Defaults to true
        grace_period_before_removal = optional(string, "P7D")    # ISO 8601 duration to wait before revoking access after a user leaves scope. Defaults to 7 days
      }))

      # Additional automatic assignment policies for this package, on top of auto_assignment_policy.
      #
      # Entra caps a single policy's membershipRule at 3,072 characters. A population too large to
      # express in one rule is split across several policies on the same package; the package's
      # assigned population is their union, so splitting a rule does not change who gets access.
      #
      # Microsoft supports more than one automatic assignment policy per package ONLY when the
      # policies do not overlap: "If a user matches more than one automatic assignment policy, this
      # is not supported and there may be subsequent problems losing access should a user fall out
      # of scope of one policy but not the other."
      # https://learn.microsoft.com/en-us/entra/id-governance/entitlement-management-access-package-auto-assignment-policy
      # Write the rules mutually exclusive. This module cannot check that for you - OData rule
      # disjointness is not decidable from the strings - so it is the caller's obligation.
      #
      # `name` is an identity, not a label: it suffixes both the policy's Entra displayName (which
      # must be unique within a package) and its Terraform state key. Keys are therefore not
      # positional, so reordering this list, or adding and removing entries, never re-keys the
      # others. Renaming an entry destroys and recreates its policy.
      #
      # Only a raw `filter` is accepted here. The structured dept_code/dept_name/title-prefix
      # fields on auto_assignment_policy exist for the single-policy convenience path; a package
      # that needs several rules is already composing them itself.
      additional_auto_assignment_policies = optional(list(object({
        name                        = string                  # Unique within the package. Suffixes the policy displayName and the Terraform state key
        filter                      = string                  # Raw OData membership rule. Must not overlap any other policy on this package
        remove_when_target_leaves   = optional(bool, true)    # Revoke access when the user no longer matches the filter. Defaults to true
        grace_period_before_removal = optional(string, "P7D") # ISO 8601 duration to wait before revoking access after a user leaves scope. Defaults to 7 days
      })), [])

      resources = optional(list(object({                    # Escape hatch :pass raw resource objects directly. Overrides group/teams/sharepoint_resources if non-empty
        display_name           = optional(string)           # Deprecated! Descriptive display name to be used for the Terraform Resource key
        resource_origin_system = string                     # The type of resource in the origin system. "SharePointOnline", "AadApplication", "AadGroup"
        resource_origin_id     = string                     # The ID of the Azure resource to be added to the Catalog and Access Package
        access_type            = optional(string, "Member") # Per-resource role override. "Member" or "Owner" for AadGroup, role uuid for AadApplication. Defaults to "Member"
      })), [])
    }))
  }))

  validation {
    condition = alltrue([
      for catalog in var.entitlement_catalogs : alltrue([
        for pkg in catalog.access_packages :
        length(pkg.sharepoint_resources) == 0 || pkg.sharepoint_base_url != ""
      ])
    ])
    error_message = "sharepoint_base_url must be set on any access package that has sharepoint_resources."
  }

  validation {
    condition = alltrue([
      for catalog in var.entitlement_catalogs : alltrue([
        for pkg in catalog.access_packages :
        pkg.sharepoint_access_type == null || contains(["Member", "Owner", "Visitor"], coalesce(pkg.sharepoint_access_type, "Member"))
      ])
    ])
    error_message = "sharepoint_access_type must be \"Member\", \"Owner\" or \"Visitor\"."
  }

  # Names key the auto-assignment policy resource. A duplicate name inside one package collapses two
  # policies onto one map key, and merge() would silently keep the last - one rule quietly stops
  # being deployed, with no plan diff to notice. Fail here instead.
  validation {
    condition = alltrue([
      for catalog in var.entitlement_catalogs : alltrue([
        for pkg in catalog.access_packages :
        length(distinct([for p in pkg.additional_auto_assignment_policies : p.name])) == length(pkg.additional_auto_assignment_policies)
      ])
    ])
    error_message = format(
      "Duplicate additional_auto_assignment_policies name on access package(s): %s. Each name must be unique within its package - it keys both the Entra policy displayName and the Terraform state address.",
      join(", ", flatten([
        for catalog in var.entitlement_catalogs : [
          for pkg in catalog.access_packages : pkg.display_name
          if length(distinct([for p in pkg.additional_auto_assignment_policies : p.name])) != length(pkg.additional_auto_assignment_policies)
        ]
      ]))
    )
  }
}
