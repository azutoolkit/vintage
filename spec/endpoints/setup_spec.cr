require "../spec_helper"

private def state_cookie(client : Azu::Testing::Client) : String?
  client.cookies[Vintage::Setup::State::COOKIE]?
end

describe "first-run setup" do
  it "shows the first step to anyone while no app exists" do
    page = Web.html("/setup")
    page.status_code.should eq 200
    page.body.should contain "Create the GitHub App"
    page.body.should contain %(action="/setup")
    page.body.should_not contain "Install on GitHub"
    page.body.should contain %(<h2 class="h2 is-next">Connect your first agent</h2>)
  end

  it "hands the browser a manifest form for GitHub, for the organization that was named" do
    client = Web.client
    started = Web.post(client, "/setup", {"owner" => "acme"})
    started.status_code.should eq 303
    started.location.should eq "/setup/github?owner=acme"

    page = Web.get(client, "/setup/github?owner=acme")
    page.status_code.should eq 200
    page.body.should contain "https://github.com/organizations/acme/settings/apps/new?state="
    page.body.should contain "name=\"manifest\""
    page.body.should contain "/setup/github/callback"
    # The specs run on a local address, where GitHub refuses a webhook.
    page.body.should_not contain "/webhooks/github"
    page.body.should_not contain "csrf"
  end

  it "refuses a name that is not a GitHub login" do
    client = Web.client
    Web.post(client, "/setup", {"owner" => "acme/../x"}).location.should eq "/setup"
    Web.get(client, "/setup").body.should contain "not a GitHub organization name"
  end

  it "does not show the manifest form to a browser that did not start setup" do
    Web.html("/setup/github?owner=acme").location.should eq "/setup"
  end

  it "stores the app GitHub created and sends the owner on to install it" do
    github = Vintage::GitHub.api.as(FakeGitHub)
    github.registration = Fixtures.registration("vintage-for-acme")
    client = Web.client
    Web.post(client, "/setup", {"owner" => "acme"})
    state = state_cookie(client).not_nil!

    response = Web.get(client, "/setup/github/callback?code=one-time&state=#{URI.encode_www_form(state)}")

    response.status_code.should eq 303
    response.location.should eq "https://github.com/apps/vintage-for-acme/installations/new"
    Vintage::GitHub::Credentials.current!.slug.should eq "vintage-for-acme"
    Web.html("/setup").body.should contain "Install on GitHub"
    Web.html("/login").body.should contain %(href="/auth/github")
  end

  it "ignores a callback whose state this server did not issue to this browser" do
    github = Vintage::GitHub.api.as(FakeGitHub)
    github.registration = Fixtures.registration
    starter = Web.client
    Web.post(starter, "/setup", {"owner" => "acme"})
    state = state_cookie(starter).not_nil!

    # another browser, with the right state in the address but no cookie
    Web.html("/setup/github/callback?code=one-time&state=#{URI.encode_www_form(state)}").location.should eq "/setup"

    # a made-up state, sent as both the parameter and the cookie
    forger = Web.client
    forged = forger.get "/setup/github/callback?code=one-time&state=made-up",
      headers: {"Accept" => "text/html", "Cookie" => "#{Vintage::Setup::State::COOKIE}=made-up"}
    forged.location.should eq "/setup"

    github.calls.should be_empty
    Vintage::GitHub::Credentials.configured?.should be_false
  end

  it "reports it when GitHub does not hand over the app" do
    client = Web.client # the fake has no registration: GitHub answers 404 to the code
    Web.post(client, "/setup", {"owner" => ""})
    state = state_cookie(client).not_nil!

    Web.get(client, "/setup/github/callback?code=stale&state=#{URI.encode_www_form(state)}").location.should eq "/setup"
    Web.get(client, "/setup").body.should contain "GitHub did not hand over the app"
    Vintage::GitHub::Credentials.configured?.should be_false
  end

  it "cannot be run again once the app exists" do
    Fixtures.app("first-app")
    github = Vintage::GitHub.api.as(FakeGitHub)
    github.registration = Fixtures.registration("second-app")
    client = Web.client

    Web.post(client, "/setup", {"owner" => "acme"}).location.should eq "/setup"
    Web.get(client, "/setup/github?owner=acme").location.should eq "/setup"
    Vintage::GitHub::Credentials.current!.slug.should eq "first-app"
    github.calls.should be_empty
  end

  it "syncs the installation GitHub sends the owner back with" do
    Fixtures.app
    github = Vintage::GitHub.api.as(FakeGitHub)
    acme = github.install("acme", 77_i64)
    github.repository(acme, "platform")

    response = Web.html("/setup/installed?installation_id=77&setup_action=install")

    response.location.should eq "/login"
    Organization.find_by!(installation_id: 77_i64).login.should eq "acme"
    page = Web.html("/setup")
    page.body.should contain "First sync"
    page.body.should contain "1 repository"
    page.body.should match(/<li class="step is-current"><span class="step-n" aria-hidden="true">4<\/span>\s*<div class="col gap-12 grow">\s*<div class="col gap-4"><h2 class="h2">Connect your first agent/)
    page.body.should contain %(href="/login">Sign in with GitHub</a>)
  end

  it "survives an installation id GitHub does not know" do
    Fixtures.app
    Web.html("/setup/installed?installation_id=999").location.should eq "/login"
    Web.html("/setup/installed?installation_id=nonsense").location.should eq "/login"
    Organization.count.should eq 0
  end
end

describe Vintage::Setup::State do
  it "accepts only a value this server sealed, presented with the same cookie, within the hour" do
    state = Vintage::Setup::State.issue

    Vintage::Setup::State.valid?(state, state).should be_true
    Vintage::Setup::State.valid?(state, nil).should be_false
    Vintage::Setup::State.valid?(state, Vintage::Setup::State.issue).should be_false
    Vintage::Setup::State.valid?("made-up", "made-up").should be_false
    Vintage::Setup::State.valid?("", "").should be_false

    expired = Vintage::Secrets.seal((Time.utc - 1.minute).to_unix.to_s, Vintage::Setup::State::BINDING)
    Vintage::Setup::State.valid?(expired, expired).should be_false
  end
end

describe Vintage::Setup::Access do
  it "asks for nothing in development" do
    Vintage::Setup::Access.open?(required: false, expected: nil).should be_true
    Vintage::Setup::Access.allowed?("", required: false, expected: nil).should be_true
  end

  it "stays closed in production until the operator chose a code" do
    Vintage::Setup::Access.open?(required: true, expected: nil).should be_false
    Vintage::Setup::Access.allowed?("", required: true, expected: nil).should be_false
    Vintage::Setup::Access.allowed?("anything", required: true, expected: nil).should be_false
  end

  it "lets only the code through in production" do
    Vintage::Setup::Access.open?(required: true, expected: "s3t-up").should be_true
    Vintage::Setup::Access.allowed?("s3t-up", required: true, expected: "s3t-up").should be_true
    Vintage::Setup::Access.allowed?("s3t-uq", required: true, expected: "s3t-up").should be_false
    Vintage::Setup::Access.allowed?("", required: true, expected: "s3t-up").should be_false
  end
end
