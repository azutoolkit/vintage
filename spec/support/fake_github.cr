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
  # Pull requests per repository (`owner/name`), with what was said and reported on them.
  getter pulls = {} of String => Array(Vintage::GitHub::PullRequest)
  getter comments = [] of {String, Int32, String}
  getter statuses = [] of {String, String, String, String}
  getter checks = {} of String => Array(Vintage::GitHub::CommitCheck)
  # {full_name, branch} => the checks GitHub requires there.
  getter required = {} of {String, String} => Array(String)
  getter calls = [] of String
  property registration : Vintage::GitHub::AppRegistration?
  property failure : Vintage::GitHub::Error?
  # Called while a pull request is being written.
  property on_update : Proc(Nil)?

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

  # A pull request someone opened on GitHub. `head_repository` differs from `full_name` for a fork.
  def open_pull(full_name : String, title : String, head : String, sha : String, base : String = "main",
                body : String = "", author : String = "ana", draft : Bool = false,
                head_repository : String = full_name) : Vintage::GitHub::PullRequest
    list = pulls[full_name] ||= [] of Vintage::GitHub::PullRequest
    pull = Vintage::GitHub::PullRequest.new(list.size + 1, "open", false, draft, title, body, head, sha, head_repository,
      base, author, "https://github.com/#{full_name}/pull/#{list.size + 1}")
    list << pull
    pull
  end

  # Replaces the stored pull request with a changed copy and returns it.
  def change_pull(full_name : String, number : Int32, & : Vintage::GitHub::PullRequest -> Vintage::GitHub::PullRequest) : Vintage::GitHub::PullRequest
    list = pulls[full_name]
    index = list.index! { |pull| pull.number == number }
    list[index] = yield list[index]
  end

  def create_pull(token : String, full_name : String, title : String, head : String, base : String, body : String) : Vintage::GitHub::PullRequest
    record "create_pull #{full_name} #{head}"
    if (pulls[full_name]? || [] of Vintage::GitHub::PullRequest).any? { |pull| pull.open? && pull.head_ref == head && pull.base_ref == base }
      raise Vintage::GitHub::Error.new(422, "GitHub answered 422: A pull request already exists for #{head}")
    end
    open_pull(full_name, title, head, "0" * 40, base, body, author: "vintage-for-acme[bot]")
  end

  def update_pull(token : String, full_name : String, number : Int32, title : String? = nil, body : String? = nil,
                  state : String? = nil) : Vintage::GitHub::PullRequest
    record "update_pull #{full_name}##{number}"
    on_update.try(&.call)
    pull(token, full_name, number)
    change_pull(full_name, number) { |pull| pull.copy_with(title: title || pull.title, body: body || pull.body, state: state || pull.state) }
  end

  def pull(token : String, full_name : String, number : Int32) : Vintage::GitHub::PullRequest
    record "pull #{full_name}##{number}"
    pulls[full_name]?.try(&.find { |pull| pull.number == number }) || raise Vintage::GitHub::Error.new(404, "GitHub answered 404: Not Found")
  end

  def open_pulls(token : String, full_name : String) : Array(Vintage::GitHub::PullRequest)
    record "open_pulls #{full_name}"
    (pulls[full_name]? || [] of Vintage::GitHub::PullRequest).select(&.open?)
  end

  def comment(token : String, full_name : String, number : Int32, body : String) : Nil
    record "comment #{full_name}##{number}"
    comments << {full_name, number, body}
  end

  def set_status(token : String, full_name : String, sha : String, state : String, description : String,
                 target_url : String, context : String) : Nil
    record "set_status #{full_name} #{state}"
    statuses << {sha, state, description, context}
  end

  def commit_checks(token : String, full_name : String, sha : String) : Array(Vintage::GitHub::CommitCheck)
    record "commit_checks #{full_name}"
    checks[sha]? || [] of Vintage::GitHub::CommitCheck
  end

  def required_checks(token : String, full_name : String, branch : String) : Array(String)
    record "required_checks #{full_name}"
    required[{full_name, branch}]? || [] of String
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
