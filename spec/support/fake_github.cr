# GitHub as the specs see it: organizations, their people, teams and repositories kept in memory, served through
# the same `Vintage::GitHub::Api` the real client implements. Tokens are "token-<installation id>".
class FakeGitHub < Vintage::GitHub::Api
  class Org
    property account : Vintage::GitHub::Account
    property suspended = false
    property repositories = [] of Vintage::GitHub::Repository
    property members = [] of Vintage::GitHub::Member
    property teams = {} of Vintage::GitHub::Team => Array(Vintage::GitHub::Member)
    # {full_name, login} => permission; a member without an entry can read.
    property permissions = {} of {String, String} => Vintage::GitHub::Permission

    def initialize(@account)
    end
  end

  getter installations = {} of Int64 => Org
  getter calls = [] of String
  property registration : Vintage::GitHub::AppRegistration?
  property failure : Vintage::GitHub::Error?

  @next_id = 1000_i64

  def next_id : Int64
    @next_id += 1
  end

  # Installs the app on a new organization (or, with `type: "User"`, a personal account) and returns it.
  def install(login : String, installation_id : Int64 = next_id, type : String = "Organization") : Org
    org = Org.new(Vintage::GitHub::Account.new(next_id, login, type, nil))
    installations[installation_id] = org
    org
  end

  def installation_id(org : Org) : Int64
    installations.key_for(org)
  end

  def member(org : Org, login : String, admin : Bool = false) : Vintage::GitHub::Member
    member = Vintage::GitHub::Member.new(next_id, login, nil, admin)
    org.members << member
    member
  end

  def repository(org : Org, name : String, default_branch : String = "main", visible_to_all : Bool = false) : Vintage::GitHub::Repository
    repository = Vintage::GitHub::Repository.new(next_id, name, "#{org.account.login}/#{name}", default_branch, !visible_to_all, false)
    org.repositories << repository
    repository
  end

  def team(org : Org, slug : String, members : Array(Vintage::GitHub::Member)) : Vintage::GitHub::Team
    team = Vintage::GitHub::Team.new(next_id, slug, slug.capitalize)
    org.teams[team] = members
    team
  end

  def convert_manifest(code : String) : Vintage::GitHub::AppRegistration
    record "convert_manifest"
    registration || raise Vintage::GitHub::Error.new(404, "GitHub answered 404 to POST /app-manifests: Not Found")
  end

  def installation(app : Vintage::GitHub::AppIdentity, installation_id : Int64) : Vintage::GitHub::Installation
    record "installation #{installation_id}"
    org = installations[installation_id]? || raise Vintage::GitHub::Error.new(404, "GitHub answered 404: Not Found")
    Vintage::GitHub::Installation.new(installation_id, org.account, org.suspended)
  end

  def installation_token(app : Vintage::GitHub::AppIdentity, installation_id : Int64) : Vintage::GitHub::InstallationToken
    record "installation_token #{installation_id}"
    installations[installation_id]? || raise Vintage::GitHub::Error.new(404, "GitHub answered 404: Not Found")
    Vintage::GitHub::InstallationToken.new("token-#{installation_id}", Time.utc + 1.hour)
  end

  def repositories(token : String) : Array(Vintage::GitHub::Repository)
    record "repositories"
    org(token).repositories.dup
  end

  def members(token : String, org : String) : Array(Vintage::GitHub::Member)
    record "members #{org}"
    org(token).members.dup
  end

  def teams(token : String, org : String) : Array(Vintage::GitHub::Team)
    record "teams #{org}"
    org(token).teams.keys
  end

  def team_members(token : String, org : String, team_slug : String) : Array(Vintage::GitHub::Member)
    record "team_members #{org}/#{team_slug}"
    org(token).teams.find { |team, _| team.slug == team_slug }.try(&.[1].dup) || [] of Vintage::GitHub::Member
  end

  def permission(token : String, full_name : String, login : String) : Vintage::GitHub::Permission
    record "permission #{full_name} #{login}"
    org = org(token)
    org.permissions[{full_name, login}]? ||
      (org.members.any? { |m| m.login == login } ? Vintage::GitHub::Permission::Read : Vintage::GitHub::Permission::None)
  end

  private def record(call : String) : Nil
    calls << call
    failure.try { |error| raise error }
  end

  private def org(token : String) : Org
    id = token.lchop("token-").to_i64? || raise Vintage::GitHub::Error.new(401, "GitHub answered 401: Bad credentials")
    installations[id]? || raise Vintage::GitHub::Error.new(401, "GitHub answered 401: Bad credentials")
  end
end
