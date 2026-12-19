require "../spec_helper"

ORG_PAGES = %w[inbox landing settings/repositories]

describe "organization pages" do
  it "send a signed-out visitor to sign in and bring them back afterwards" do
    member = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [member], repositories: ["platform"])
    visitor = Web.client

    response = Web.get(visitor, "/acme/landing")
    response.status_code.should eq 303
    response.location.should eq "/login"

    signed_in = Web.post(visitor, "/login", {"email" => member.email, "password" => Fixtures::PASSWORD})
    signed_in.location.should eq "/acme/landing"
  end

  it "show a member their organization: inbox, landing and repositories" do
    member = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [member], repositories: ["platform", "billing"])
    client = Web.signed_in_as(member)

    inbox = Web.get(client, "/acme/inbox")
    inbox.status_code.should eq 200
    inbox.body.should contain "Nothing is waiting for you"
    inbox.body.should contain "2 repositories"

    landing = Web.get(client, "/acme/landing")
    landing.status_code.should eq 200
    landing.body.should contain %(href="/acme/landing/platform")
    landing.body.should contain "Landing is off, review only"

    repositories = Web.get(client, "/acme/settings/repositories")
    repositories.status_code.should eq 200
    repositories.body.should contain "acme/billing"
    repositories.body.should_not contain "Sync now"
  end

  it "answer 404 for another organization, the same as for one that does not exist" do
    mchen = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
    Fixtures.organization("globex", members: [Fixtures.user("hank")], repositories: ["reactor-secrets"])
    client = Web.signed_in_as(mchen)

    ORG_PAGES.each do |page|
      other = Web.get(client, "/globex/#{page}")
      other.status_code.should eq(404), "expected /globex/#{page} to be hidden"
      other.body.should_not contain "reactor-secrets"
      Web.get(client, "/no-such-org/#{page}").status_code.should eq 404
    end
    Web.get(client, "/globex").status_code.should eq 404
    Web.post(client, "/globex/settings/repositories/sync").status_code.should eq 404
  end

  it "list only the viewer's organizations in the switcher and the chooser" do
    mchen = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [mchen])
    Fixtures.organization("acme-labs", members: [mchen])
    Fixtures.organization("globex", members: [Fixtures.user("hank")])
    client = Web.signed_in_as(mchen)

    [Web.get(client, "/orgs"), Web.get(client, "/acme/inbox")].each do |page|
      page.status_code.should eq 200
      page.body.should contain "acme-labs"
      page.body.should_not contain "globex"
    end
  end

  it "take a member of one organization straight to its inbox" do
    mchen = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [mchen])
    client = Web.signed_in_as(mchen)

    chooser = Web.get(client, "/orgs")
    chooser.status_code.should eq 303
    chooser.location.should eq "/acme/inbox"
    Web.get(client, "/orgs?all=1").status_code.should eq 200
    Web.get(client, "/acme").location.should eq "/acme/inbox"
  end

  it "tell a local account why it sees no organization" do
    Fixtures.organization("acme", members: [Fixtures.user("mchen")])
    client = Web.signed_in_as(Fixtures.local_user)

    page = Web.get(client, "/orgs")
    page.status_code.should eq 200
    page.body.should contain "local account"
    page.body.should_not contain "acme"
    Web.get(client, "/acme/inbox").status_code.should eq 404
  end

  it "stop showing an organization once the app is removed from it" do
    mchen = Fixtures.user("mchen")
    acme = Fixtures.organization("acme", members: [mchen])
    client = Web.signed_in_as(mchen)
    Web.get(client, "/acme/inbox").status_code.should eq 200

    acme.state = Organization::REMOVED
    acme.save!

    Web.get(client, "/acme/inbox").status_code.should eq 404
  end

  describe "sync now" do
    it "is for owners: a member gets 403 and nothing is read from GitHub" do
      owner = Fixtures.user("dkim")
      member = Fixtures.user("mchen")
      Fixtures.app
      Fixtures.organization("acme", members: [member], admins: [owner])
      github = Vintage::GitHub.api.as(FakeGitHub)

      Web.post(Web.signed_in_as(member), "/acme/settings/repositories/sync").status_code.should eq 403
      github.calls.should be_empty
    end

    it "reads the installation again for an owner" do
      owner = Fixtures.user("dkim")
      Fixtures.app
      acme = Fixtures.organization("acme", admins: [owner])
      github = Vintage::GitHub.api.as(FakeGitHub)
      installed = github.install("acme", acme.installation_id.not_nil!)
      installed.account = Vintage::GitHub::Account.new(acme.github_id, "acme", "Organization", nil)
      installed.members << Vintage::GitHub::Member.new(owner.github_id.not_nil!, "dkim", nil, true)
      github.repository(installed, "platform")
      client = Web.signed_in_as(owner)

      Web.get(client, "/acme/settings/repositories").body.should contain "Sync now"
      response = Web.post(client, "/acme/settings/repositories/sync")

      response.status_code.should eq 303
      response.location.should eq "/acme/settings/repositories"
      Web.get(client, "/acme/settings/repositories").body.should contain "acme/platform"
    end

    it "says so when GitHub cannot be read, and changes nothing" do
      owner = Fixtures.user("dkim")
      Fixtures.app
      Fixtures.organization("acme", admins: [owner], repositories: ["platform"])
      client = Web.signed_in_as(owner) # the fake GitHub does not know the installation: it answers 404

      Web.post(client, "/acme/settings/repositories/sync").location.should eq "/acme/settings/repositories"
      page = Web.get(client, "/acme/settings/repositories")
      page.body.should contain "GitHub could not be read"
      page.body.should contain "acme/platform"
    end

    it "needs the CSRF token" do
      owner = Fixtures.user("dkim")
      Fixtures.organization("acme", admins: [owner])
      client = Web.signed_in_as(owner)

      response = client.post "/acme/settings/repositories/sync", headers: {"Accept" => "text/html", "X-CSRF-TOKEN" => "forged"}
      response.status_code.should eq 403
    end
  end
end

describe Vintage::SignInGate do
  it "leaves the public paths open" do
    %w[/ /login /register /health /setup /setup/github /auth/github /webhooks/github /assets/vintage.css /mcp /api/v1/x].each do |path|
      Vintage::SignInGate.public?(path).should be_true, "expected #{path} to be public"
    end
  end

  it "closes everything else" do
    %w[/orgs /account /acme /acme/inbox /setupx /logout /authx /loginx].each do |path|
      Vintage::SignInGate.public?(path).should be_false, "expected #{path} to need a sign-in"
    end
  end

  it "does not keep a destination for a request that is not a page view" do
    visitor = Web.client
    Web.post(visitor, "/acme/settings/repositories/sync").location.should eq "/login"

    user = Fixtures.local_user
    Web.post(visitor, "/login", {"email" => user.email, "password" => Fixtures::PASSWORD}).location.should eq "/orgs"
  end
end
