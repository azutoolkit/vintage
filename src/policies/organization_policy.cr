module Vintage
  # What a signed-in person may do with an organization. The principal carries the person's GitHub id
  # (`social_uid`); membership and role are what the last sync read from GitHub.
  struct OrganizationPolicy
    include Azu::Policy(Organization)

    # See the organization and everything listed under it.
    def show? : Bool
      record.state != Organization::REMOVED && !membership.nil?
    end

    # Change its settings: owners of the GitHub organization (or the account itself for a personal one).
    def admin? : Bool
      record.state != Organization::REMOVED && membership.try(&.admin?) == true
    end

    private def membership : Membership?
      Organizations::Directory.membership(record, principal.social_uid.try(&.to_i64?))
    end
  end
end
