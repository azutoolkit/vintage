module Vintage
  module Organizations
    # Which organizations a person belongs to. Membership comes from GitHub: a row in `memberships` for the
    # person's GitHub id, written by `Organizations::Sync`. A user without a GitHub identity belongs to none.
    module Directory
      def self.for(user : User) : Array(Organization)
        return [] of Organization unless github_id = user.github_id
        ids = Membership.where(github_user_id: github_id).all.map(&.organization_id)
        return [] of Organization if ids.empty?
        Organization.where(id: ids).where.not(state: Organization::REMOVED).order(login: :asc).all
      end

      def self.membership(organization : Organization, github_id : Int64?) : Membership?
        return unless github_id && (id = organization.id)
        Membership.find_by(organization_id: id, github_user_id: github_id)
      end
    end
  end
end
