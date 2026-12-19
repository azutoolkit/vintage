module Vintage
  module Organizations
    # Reads one installation from GitHub and makes the database match it: the organization, the
    # repositories the installation can reach, the members with their role, the teams and who is in them.
    # GitHub is asked first and the database is changed in one transaction, so a failed call changes nothing.
    class Sync
      record Snapshot, installation : GitHub::Installation, repositories : Array(GitHub::Repository),
        members : Array(GitHub::Member), teams : Hash(GitHub::Team, Array(GitHub::Member))

      def initialize(@api : GitHub::Api = GitHub.api)
      end

      def run(installation_id : Int64) : Organization
        app = GitHub::Credentials.current!.identity
        snapshot = read(app, installation_id)
        organization = VintageDB.transaction { write(snapshot) }.as(Organization)
        catch_up(organization)
        organization
      end

      # Pull requests opened while no webhook reached Vintage become reviews now, where a repository mirrors them.
      private def catch_up(organization : Organization) : Nil
        Repository.where(organization_id: organization.id.not_nil!, pull_requests: true, state: Repository::ACTIVE).all.each do |repository|
          Background.sync_pulls(repository.id.not_nil!)
        end
      end

      private def read(app : GitHub::AppIdentity, installation_id : Int64) : Snapshot
        installation = @api.installation(app, installation_id)
        token = @api.installation_token(app, installation_id).token
        account = installation.account
        repositories = @api.repositories(token)
        teams = {} of GitHub::Team => Array(GitHub::Member)

        if account.organization?
          members = @api.members(token, account.login)
          @api.teams(token, account.login).each do |team|
            teams[team] = @api.team_members(token, account.login, team.slug)
          end
        else
          # A personal account has one member: its owner.
          members = [GitHub::Member.new(account.id, account.login, account.avatar_url, admin: true)]
        end

        Snapshot.new(installation, repositories, members, teams)
      end

      private def write(snapshot : Snapshot) : Organization
        organization = write_organization(snapshot.installation)
        id = organization.id.not_nil!
        write_repositories(id, snapshot.repositories)
        write_members(id, snapshot.members)
        write_teams(id, snapshot.teams)
        organization
      end

      private def write_organization(installation : GitHub::Installation) : Organization
        account = installation.account
        organization = Organization.find_by(github_id: account.id) ||
                       Organization.new(account.id, account.login, free_slug(account.login), account.type)
        organization.login = account.login
        organization.account_type = account.type
        organization.avatar_url = account.avatar_url
        organization.installation_id = installation.id
        organization.state = installation.suspended ? Organization::SUSPENDED : Organization::ACTIVE
        organization.synced_at = Time.utc
        organization.save!
        organization
      end

      # The login, unless the application answers that path itself or another organization holds the slug
      # (GitHub logins can be renamed and reused).
      private def free_slug(login : String) : String
        slug = Organization.slug_for(login)
        Organization.exists?(slug: slug) ? "#{slug}-#{Random::Secure.hex(3)}" : slug
      end

      private def write_repositories(organization_id : Int64, listed : Array(GitHub::Repository)) : Nil
        listed.each do |repo|
          record = Repository.find_by(github_id: repo.id) ||
                   Repository.new(organization_id, repo.id, repo.name, repo.full_name)
          record.organization_id = organization_id
          record.name = repo.name
          record.full_name = repo.full_name
          record.default_branch = repo.default_branch
          record.visibility = repo.private ? "private" : "public"
          record.archived = repo.archived
          record.state = Repository::ACTIVE
          record.save!
        end

        gone = Repository.where(organization_id: organization_id, state: Repository::ACTIVE)
        gone = gone.where.not(github_id: listed.map(&.id)) unless listed.empty?
        gone.update_all(state: Repository::REMOVED, updated_at: Time.utc)
      end

      private def write_members(organization_id : Int64, listed : Array(GitHub::Member)) : Nil
        listed.each do |member|
          record = Membership.find_by(organization_id: organization_id, github_user_id: member.id) ||
                   Membership.new(organization_id, member.id, member.login)
          record.login = member.login
          record.avatar_url = member.avatar_url
          record.role = member.admin ? Membership::ADMIN : Membership::MEMBER
          record.save!
        end

        gone = Membership.where(organization_id: organization_id)
        gone = gone.where.not(github_user_id: listed.map(&.id)) unless listed.empty?
        gone.delete_all
      end

      private def write_teams(organization_id : Int64, listed : Hash(GitHub::Team, Array(GitHub::Member))) : Nil
        listed.each do |team, members|
          record = Team.find_by(organization_id: organization_id, github_id: team.id) ||
                   Team.new(organization_id, team.id, team.slug, team.name)
          record.slug = team.slug
          record.name = team.name
          record.save!
          write_team_members(record.id.not_nil!, members)
        end

        gone = Team.where(organization_id: organization_id)
        gone = gone.where.not(github_id: listed.keys.map(&.id)) unless listed.empty?
        gone.delete_all
      end

      private def write_team_members(team_id : Int64, listed : Array(GitHub::Member)) : Nil
        listed.each do |member|
          record = TeamMember.find_by(team_id: team_id, github_user_id: member.id) ||
                   TeamMember.new(team_id, member.id, member.login)
          record.login = member.login
          record.save!
        end

        gone = TeamMember.where(team_id: team_id)
        gone = gone.where.not(github_user_id: listed.map(&.id)) unless listed.empty?
        gone.delete_all
      end
    end
  end
end
