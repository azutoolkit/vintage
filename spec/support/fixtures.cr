require "crypto/bcrypt/password"

# Rows the specs need, written the way the app writes them.
module Fixtures
  PASSWORD = "correct horse battery"
  DIGEST   = Crypto::Bcrypt::Password.create(PASSWORD, cost: 4).to_s

  @@github_id = 5000_i64

  def self.github_id : Int64
    @@github_id += 1
  end

  # A person who signed in with GitHub before (and, for the specs, also has a local password).
  def self.user(login : String) : User
    user = User.new("#{login}@example.test", DIGEST)
    user.github_id = github_id
    user.login = login
    user.save!
    user
  end

  def self.local_user(email : String = "local@example.test") : User
    user = User.new(email, DIGEST)
    user.save!
    user
  end

  def self.organization(login : String, members : Array(User) = [] of User, admins : Array(User) = [] of User,
                        repositories : Array(String) = [] of String) : Organization
    organization = Organization.new(github_id, login, Organization.slug_for(login))
    organization.installation_id = github_id
    organization.synced_at = Time.utc
    organization.save!
    id = organization.id.not_nil!
    (members + admins).each do |user|
      Membership.new(id, user.github_id.not_nil!, user.login.not_nil!,
        admins.includes?(user) ? Membership::ADMIN : Membership::MEMBER).save!
    end
    repositories.each { |name| Repository.new(id, github_id, name, "#{login}/#{name}").save! }
    organization
  end

  # A GitHub App as `/setup` stores it. The key is never used: the fake GitHub does not check signatures.
  def self.app(slug : String = "vintage-for-acme", webhook_secret : String = "hook-secret") : Vintage::GitHub::Credentials
    Vintage::GitHub::Credentials.store(registration(slug, webhook_secret))
  end

  def self.registration(slug : String = "vintage-for-acme", webhook_secret : String = "hook-secret") : Vintage::GitHub::AppRegistration
    Vintage::GitHub::AppRegistration.new(4242_i64, slug, "Vintage for acme", "Iv1.client", "client-secret",
      webhook_secret, "-----BEGIN RSA PRIVATE KEY-----\nnot-a-real-key\n-----END RSA PRIVATE KEY-----\n",
      "https://github.com/apps/#{slug}", "acme")
  end

  def self.repository(organization : Organization, name : String) : Repository
    Repository.find_by!(organization_id: organization.id.not_nil!, name: name)
  end

  # The bare repository behind `repository` on the specs' local host, created on first use.
  def self.workshop(repository : Repository) : Vintage::Hosts::Workshop
    Vintage::Hosts::Workshop.for(Vintage::Hosts.current.as(Vintage::Hosts::Local), repository)
  end

  # A repository with one commit on main: README.md and src/app.rb.
  def self.seeded(repository : Repository) : Vintage::Hosts::Workshop
    workshop = workshop(repository)
    workshop.commit("main", "Start", {
      "README.md"  => "# App\n\nA small service.\n",
      "src/app.rb" => (1..12).map { |n| "line #{n}" }.join("\n") + "\n",
    })
    workshop
  end

  def self.author(user : User) : Vintage::Reviews::Author
    Vintage::Reviews::Author.user(user)
  end

  # An agent of `organization` supervised by `supervisor` (a member), and its token. `repositories` are names;
  # nil gives it every repository.
  def self.agent(organization : Organization, supervisor : User, name : String = "refactor-bot",
                 repositories : Array(String)? = nil) : {Agent, String}
    member = Membership.find_by!(organization_id: organization.id.not_nil!, login: supervisor.login.not_nil!)
    ids = repositories.try(&.map { |repository| repository(organization, repository).id.not_nil! })
    created = Vintage::Agents::Registry.create(organization, "@spec", name, member, ids)
    {created.agent, created.token}
  end
end

# The local host, except that the people in `denied` may do nothing in any repository.
class DenyingHost < Vintage::Hosts::Host
  def initialize(@host : Vintage::Hosts::Local, @denied : Array(String))
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    @denied.includes?(login) ? Vintage::GitHub::Permission::None : @host.permission(organization, repository, login)
  end
end

# The local host with an installation token, as a repository on GitHub has: reviews can be mirrored as pull requests.
class TokenHost < Vintage::Hosts::Host
  def initialize(@host : Vintage::Hosts::Local)
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    @host.permission(organization, repository, login)
  end

  def api_token(organization : Organization) : String?
    "token-#{organization.installation_id}"
  end

  def speculated(repository : Repository, mirror : Vintage::Git::Mirror, sha : String) : Nil
    @host.speculated(repository, mirror, sha)
  end
end
