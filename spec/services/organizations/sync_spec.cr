require "../../spec_helper"

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

describe Vintage::Organizations::Sync do
  it "refuses without a GitHub App" do
    expect_raises(Vintage::GitHub::Error, "not set up") { Vintage::Organizations::Sync.new(github).run(1_i64) }
  end

  it "creates the organization with its repositories, members and teams" do
    Fixtures.app
    acme = github.install("Acme", 77_i64)
    owner = github.member(acme, "dkim", admin: true)
    reviewer = github.member(acme, "mchen")
    github.repository(acme, "platform")
    github.repository(acme, "docs", default_branch: "trunk", visible_to_all: true)
    github.team(acme, "payments", [reviewer])

    organization = Vintage::Organizations::Sync.new(github).run(77_i64)

    organization.login.should eq "Acme"
    organization.slug.should eq "acme"
    organization.installation_id.should eq 77
    organization.state.should eq Organization::ACTIVE
    organization.synced_at.should_not be_nil

    repositories = Repository.where(organization_id: organization.id.not_nil!).order(name: :asc).all
    repositories.map(&.full_name).should eq ["Acme/docs", "Acme/platform"]
    repositories.first.default_branch.should eq "trunk"
    repositories.first.private?.should be_false
    repositories.last.private?.should be_true

    members = Membership.where(organization_id: organization.id.not_nil!).order(login: :asc).all
    members.map { |m| {m.login, m.role} }.should eq [{"dkim", "admin"}, {"mchen", "member"}]
    members.first.github_user_id.should eq owner.id

    team = Team.find_by!(organization_id: organization.id.not_nil!, slug: "payments")
    TeamMember.where(team_id: team.id.not_nil!).all.map(&.login).should eq ["mchen"]
  end

  it "copies the checks GitHub requires, which landing waits for until an owner names their own" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    github.repository(acme, "platform", default_branch: "trunk")
    github.repository(acme, "docs")
    github.required[{"acme/platform", "trunk"}] = ["unit", Vintage::PullRequests::CONTEXT, "lint"]
    Vintage::Organizations::Sync.new(github).run(77_i64)

    platform = Repository.find_by!(full_name: "acme/platform")
    platform.required_check_names.should eq ["unit", "lint"]
    platform.checks_from_github?.should be_true
    Repository.find_by!(full_name: "acme/docs").required_check_names.should be_empty

    platform.required_checks = "e2e"
    platform.save!
    github.required[{"acme/platform", "trunk"}] = ["build"]
    Vintage::Organizations::Sync.new(github).run(77_i64)
    platform = Repository.find_by!(full_name: "acme/platform")
    platform.required_check_names.should eq ["e2e"]
    platform.github_check_names.should eq ["build"]
  end

  it "follows GitHub on the next run: removed repositories, members and teams go" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    github.member(acme, "dkim", admin: true)
    leaving = github.member(acme, "jonas")
    github.repository(acme, "platform")
    old = github.repository(acme, "legacy")
    team = github.team(acme, "payments", [leaving])
    organization = Vintage::Organizations::Sync.new(github).run(77_i64)

    acme.members.delete(leaving)
    acme.repositories.delete(old)
    acme.teams.delete(team)
    github.repository(acme, "billing")
    again = Vintage::Organizations::Sync.new(github).run(77_i64)

    again.id.should eq organization.id
    id = organization.id.not_nil!
    Repository.where(organization_id: id, state: Repository::ACTIVE).order(name: :asc).all.map(&.name).should eq ["billing", "platform"]
    Repository.find_by!(github_id: old.id).state.should eq Repository::REMOVED
    Membership.where(organization_id: id).all.map(&.login).should eq ["dkim"]
    Team.where(organization_id: id).count.should eq 0
    Organization.count.should eq 1
  end

  it "treats a personal account as an organization of one owner" do
    Fixtures.app
    personal = github.install("octocat", 78_i64, type: "User")
    github.repository(personal, "dotfiles")

    organization = Vintage::Organizations::Sync.new(github).run(78_i64)

    members = Membership.where(organization_id: organization.id.not_nil!).all
    members.map { |m| {m.login, m.role, m.github_user_id} }.should eq [{"octocat", "admin", personal.account.id}]
    github.calls.should_not contain "members octocat"
  end

  it "keeps a reserved path free: an organization named login gets another slug" do
    Fixtures.app
    github.install("login", 79_i64)

    Vintage::Organizations::Sync.new(github).run(79_i64).slug.should eq "login-org"
  end

  it "writes nothing when GitHub fails part way" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    github.repository(acme, "platform")
    github.failure = Vintage::GitHub::Error.new(502, "GitHub answered 502: Bad Gateway")

    expect_raises(Vintage::GitHub::Error) { Vintage::Organizations::Sync.new(github).run(77_i64) }
    Organization.count.should eq 0
    Repository.count.should eq 0
  end

  it "marks a suspended installation" do
    Fixtures.app
    acme = github.install("acme", 77_i64)
    acme.suspended = true

    Vintage::Organizations::Sync.new(github).run(77_i64).state.should eq Organization::SUSPENDED
  end
end
