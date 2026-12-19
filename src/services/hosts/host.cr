require "base64"

module Vintage
  # Where repositories live. `GitHubApp` is the real thing: it fetches with the installation's token and asks
  # GitHub what a person may do. `Local` reads bare repositories from a directory and trusts the membership
  # rows; it exists for the specs, development and the demo seed, and is refused in production.
  module Hosts
    abstract class Host
      # Where to fetch `repository` from, with the credentials to do it.
      abstract def remote(organization : Organization, repository : Repository) : Git::Remote
      # What the person with this GitHub login may do in `repository`.
      abstract def permission(organization : Organization, repository : Repository, login : String) : GitHub::Permission

      # A token for GitHub's API on behalf of `organization`, or nil where no GitHub stands behind this host:
      # pull requests are mirrored, and checks asked for, only with one.
      def api_token(organization : Organization) : String?
        nil
      end

      # Called when a commit was pushed to a landing branch for testing. GitHub starts CI by itself.
      def speculated(repository : Repository, mirror : Git::Mirror, sha : String) : Nil
      end
    end

    class GitHubApp < Host
      # A token is asked for again this long before GitHub would refuse it.
      MARGIN = 5.minutes

      @tokens = {} of Int64 => GitHub::InstallationToken
      @lock = Mutex.new

      def initialize(@api : GitHub::Api = GitHub.api)
      end

      def remote(organization : Organization, repository : Repository) : Git::Remote
        token = token(organization)
        basic = Base64.strict_encode("x-access-token:#{token}")
        Git::Remote.new("#{GitHub::WEB_URL}/#{repository.full_name}.git", {
          "GIT_ALLOW_PROTOCOL" => "https",
          "GIT_CONFIG_COUNT"   => "1",
          "GIT_CONFIG_KEY_0"   => "http.#{GitHub::WEB_URL}/.extraheader",
          "GIT_CONFIG_VALUE_0" => "Authorization: Basic #{basic}",
        })
      end

      def permission(organization : Organization, repository : Repository, login : String) : GitHub::Permission
        @api.permission(token(organization), repository.full_name, login)
      end

      def api_token(organization : Organization) : String?
        token(organization)
      end

      private def token(organization : Organization) : String
        installation_id = organization.installation_id ||
                          raise GitHub::Error.new(404, "#{organization.login} has no installation of the Vintage GitHub App")
        @lock.synchronize do
          cached = @tokens[installation_id]?
          if cached.nil? || cached.expires_at - MARGIN < Time.utc
            cached = @api.installation_token(GitHub::Credentials.current!.identity, installation_id)
            @tokens[installation_id] = cached
          end
          cached.token
        end
      end
    end

    class Local < Host
      # Where the stand-in for CI reads its answer from, in the tested commit.
      CI_FILE = ".vintage/local-ci"
      # The local CI's tests: see `unmet`. A path under spec/, so a proof can name it.
      EXPECT_FILE = "spec/local_ci_spec.txt"

      getter root : String

      def initialize(@root : String, @ci : Bool = true)
      end

      # A local repository has no CI, so this host answers in its place: a commit passes unless its
      # `.vintage/local-ci` file says `fail`. That is enough to try landing, a failing change and a red branch.
      def speculated(repository : Repository, mirror : Git::Mirror, sha : String) : Nil
        return unless @ci
        failing = mirror.file(sha, CI_FILE).try(&.includes?("fail")) || false
        unmet = failing ? nil : unmet(mirror, sha)
        Landing::Checks.record(repository, sha, "local-ci", failing || unmet ? Check::FAILED : Check::PASSED,
          failing ? "#{CI_FILE} says fail" : unmet)
      end

      # A test, as far as the local CI runs one: each line `expect <path> contains <text>` of `EXPECT_FILE` fails
      # the commit when that file does not contain that text. The first unmet expectation, or nil.
      private def unmet(mirror : Git::Mirror, sha : String) : String?
        mirror.file(sha, EXPECT_FILE).try do |text|
          text.each_line do |line|
            next unless found = line.match(/\Aexpect (\S+) contains (.+)\z/)
            content = mirror.file(sha, found[1]) || ""
            return "#{found[1]} does not contain #{found[2]}" unless content.includes?(found[2])
          end
        end
        nil
      end

      # `<root>/<owner>/<name>.git`
      def path(repository : Repository) : String
        File.join(root, "#{repository.full_name}.git")
      end

      def remote(organization : Organization, repository : Repository) : Git::Remote
        Git::Remote.new(File.expand_path(path(repository)), {"GIT_ALLOW_PROTOCOL" => "file"})
      end

      def permission(organization : Organization, repository : Repository, login : String) : GitHub::Permission
        member = Membership.find_by(organization_id: organization.id.not_nil!, login: login)
        return GitHub::Permission::None unless member
        member.admin? ? GitHub::Permission::Admin : GitHub::Permission::Write
      end
    end

    LOCAL = "VINTAGE_LOCAL_REPOSITORIES"

    class_property current : Host { default }

    # GitHub, unless a development or test process names a directory of local repositories.
    def self.default : Host
      root = Azu::Env.fetch?(LOCAL)
      if root && !Azu::CONFIG.strict_environment?
        Local.new(root)
      else
        GitHubApp.new
      end
    end
  end
end
