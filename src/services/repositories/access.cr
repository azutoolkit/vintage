module Vintage
  module Repositories
    # What one person may do in the repositories of one organization. It follows GitHub: reading a review needs
    # read access to its repository, approving and landing need write access.
    #
    # An owner of the organization may do everything. A repository that is not private can be read by every
    # member. Everything else is asked of the host and remembered for ten minutes.
    class Access
      REMEMBER = 10.minutes

      def initialize(@organization : Organization, @membership : Membership?, @host : Hosts::Host = Hosts.current)
        @asked = {} of Int64 => GitHub::Permission
      end

      def self.for(organization : Organization, user : User) : Access
        new(organization, Organizations::Directory.membership(organization, user.github_id))
      end

      def permission(repository : Repository) : GitHub::Permission
        member = @membership
        return GitHub::Permission::None unless member && repository.organization_id == @organization.id
        return GitHub::Permission::Admin if member.admin?
        @asked[repository.id.not_nil!] ||= begin
          granted = asked(repository, member.login)
          !repository.private? && granted.none? ? GitHub::Permission::Read : granted
        end
      end

      def read?(repository : Repository) : Bool
        permission(repository).read?
      end

      def write?(repository : Repository) : Bool
        permission(repository).write?
      end

      def readable(repositories : Array(Repository)) : Array(Repository)
        repositories.select { |repository| read?(repository) }
      end

      # A host that cannot be reached grants nothing: the page says the repository is not there rather than
      # showing code to someone whose access is unknown.
      private def asked(repository : Repository, login : String) : GitHub::Permission
        key = "vintage:permission:#{repository.id}:#{login.downcase}"
        name = Azu.cache.fetch(key, REMEMBER) { @host.permission(@organization, repository, login).to_s.downcase }
        GitHub::Permission.parse?(name) || GitHub::Permission::None
      rescue ex : GitHub::Error
        Log.warn { "Could not read #{login}'s access to #{repository.full_name}: #{ex.message}" }
        GitHub::Permission::None
      end
    end
  end
end
