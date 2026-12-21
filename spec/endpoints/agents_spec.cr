require "../spec_helper"

TOKEN_ON_PAGE = /vtg_[A-Za-z0-9_-]{43}/

private def setup
  owner = Fixtures.user("owner")
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], admins: [owner], repositories: ["platform", "docs"])
  {owner, mchen, organization}
end

describe "Settings, Agents" do
  it "lets an owner make an agent and shows its token once" do
    owner, _mchen, organization = setup
    client = Web.signed_in_as(owner)

    form = Web.get(client, "/acme/settings/agents?agent=new")
    form.status_code.should eq 200
    form.body.should contain "No agents yet"
    form.body.should contain %(name="supervisor")

    response = Web.post(client, "/acme/settings/agents", {"name" => "Refactor-Bot", "supervisor" => "mchen", "scope" => "all"})
    response.status_code.should eq 303
    response.location.should eq "/acme/settings/agents?agent=refactor-bot"
    agent = Agent.find_by!(organization_id: organization.id.not_nil!, name: "refactor-bot")
    agent.created_by.should eq "@owner"
    agent.supervisor_login.should eq "mchen"

    page = Web.get(client, response.location.not_nil!)
    token = page.body.match(TOKEN_ON_PAGE).try(&.[0]).not_nil!
    Vintage::Agents::Token.digest(token).should eq agent.token_digest
    page.body.should contain "Never connected"
    page.body.should contain "/mcp"
    page.body.should contain "claude mcp add"
    page.body.should contain "vintage_wait_for_work"

    # Shown once: the next page has the command with a placeholder, and the database only a digest.
    again = Web.get(client, "/acme/settings/agents?agent=refactor-bot")
    again.body.should_not match(TOKEN_ON_PAGE)
    again.body.should contain "$VINTAGE_TOKEN"
    again.body.should contain "…#{agent.token_hint}"
  end

  it "says why an agent was not made, and makes none" do
    owner, _mchen, _organization = setup
    client = Web.signed_in_as(owner)

    refused = Web.post(client, "/acme/settings/agents", {"name" => "Bad Name", "supervisor" => "mchen", "scope" => "all"})
    refused.status_code.should eq 303
    refused.location.should eq "/acme/settings/agents?agent=new"
    Web.get(client, refused.location.not_nil!).body.should contain "Name the agent with 2 to 39 lowercase letters"

    stranger = Web.post(client, "/acme/settings/agents", {"name" => "good-name", "supervisor" => "nobody", "scope" => "all"})
    Web.get(client, stranger.location.not_nil!).body.should contain "Choose a member of acme to supervise the agent"

    empty = Web.post(client, "/acme/settings/agents", {"name" => "good-name", "supervisor" => "mchen", "scope" => "some"})
    Web.get(client, empty.location.not_nil!).body.should contain "Choose at least one repository"
    Agent.count.should eq 0
  end

  it "limits an agent to the repositories ticked, and changes them later" do
    owner, mchen, organization = setup
    docs = Fixtures.repository(organization, "docs").id
    platform = Fixtures.repository(organization, "platform").id
    client = Web.signed_in_as(owner)

    Web.post_fields(client, "/acme/settings/agents", "name=docs-bot&supervisor=mchen&scope=some&repositories=#{docs}&repositories=#{platform}").status_code.should eq 303
    agent = Agent.find_by!(name: "docs-bot")
    agent.all_repositories.should be_false
    AgentRepository.where(agent_id: agent.id.not_nil!).all.map(&.repository_id).sort!.should eq [docs, platform].compact.sort!

    Web.post_fields(client, "/acme/settings/agents/docs-bot", "supervisor=owner&scope=some&repositories=#{docs}").status_code.should eq 303
    changed = Agent.find!(agent.id.not_nil!)
    changed.supervisor_login.should eq "owner"
    changed.supervisor_github_id.should eq owner.github_id
    AgentRepository.where(agent_id: agent.id.not_nil!).all.map(&.repository_id).should eq [docs]
    page = Web.get(client, "/acme/settings/agents?agent=docs-bot")
    page.body.should contain "docs-bot was updated."
    page.body.should contain "@owner"

    # Ticked boxes are ignored when "all repositories" is chosen.
    Web.post_fields(client, "/acme/settings/agents/docs-bot", "supervisor=mchen&scope=all&repositories=#{docs}")
    Agent.find!(agent.id.not_nil!).all_repositories.should be_true
    AgentRepository.count.should eq 0
    mchen.login.should eq Agent.find!(agent.id.not_nil!).supervisor_login
  end

  it "replaces and revokes a token" do
    owner, mchen, organization = setup
    agent, first = Fixtures.agent(organization, mchen)
    client = Web.signed_in_as(owner)

    replaced = Web.post(client, "/acme/settings/agents/refactor-bot/token")
    replaced.status_code.should eq 303
    page = Web.get(client, replaced.location.not_nil!)
    second = page.body.match(TOKEN_ON_PAGE).try(&.[0]).not_nil!
    second.should_not eq first
    page.body.should contain "The old one no longer works."
    Vintage::Agents::Registry.authenticate(first).should be_nil
    Vintage::Agents::Registry.authenticate(second).try(&.id).should eq agent.id

    Web.post(client, "/acme/settings/agents/refactor-bot/revoke").status_code.should eq 303
    Vintage::Agents::Registry.authenticate(second).should be_nil
    revoked = Web.get(client, "/acme/settings/agents?agent=refactor-bot")
    revoked.body.should contain "Token revoked"
    revoked.body.should contain "Give it a new token"
    revoked.body.should_not contain ">Revoke<"
  end

  it "shows members the list and lets only owners change it" do
    _owner, mchen, organization = setup
    agent, _token = Fixtures.agent(organization, mchen)
    client = Web.signed_in_as(mchen)

    page = Web.get(client, "/acme/settings/agents?agent=refactor-bot")
    page.status_code.should eq 200
    page.body.should contain "refactor-bot"
    page.body.should_not contain "New agent"
    page.body.should_not contain "Replace token"
    page.body.should_not contain "/refactor-bot/revoke"

    Web.post(client, "/acme/settings/agents", {"name" => "mine", "supervisor" => "mchen", "scope" => "all"}).status_code.should eq 403
    Web.post(client, "/acme/settings/agents/refactor-bot", {"supervisor" => "mchen", "scope" => "all"}).status_code.should eq 403
    Web.post(client, "/acme/settings/agents/refactor-bot/token").status_code.should eq 403
    Web.post(client, "/acme/settings/agents/refactor-bot/revoke").status_code.should eq 403
    Agent.count.should eq 1
    stored = Agent.find!(agent.id.not_nil!)
    stored.token_digest.should eq agent.token_digest
    stored.active?.should be_true
  end

  it "keeps one organization's agents out of another's settings" do
    owner, mchen, organization = setup
    Fixtures.agent(organization, mchen)
    ana = Fixtures.user("ana")
    Fixtures.organization("globex", admins: [ana])
    client = Web.signed_in_as(ana)

    Web.get(client, "/acme/settings/agents").status_code.should eq 404
    Web.post(client, "/acme/settings/agents/refactor-bot/revoke").status_code.should eq 404
    Web.get(client, "/globex/settings/agents?agent=refactor-bot").body.should_not contain "refactor-bot</"
    Web.post(client, "/globex/settings/agents/refactor-bot/revoke").status_code.should eq 404
    Web.post(client, "/globex/settings/agents/refactor-bot/token").status_code.should eq 404
    Agent.first!.active?.should be_true
    Web.html("/acme/settings/agents").status_code.should_not eq 200
    owner.login.should eq "owner"
  end

  it "says on the review why an instruction is not being picked up" do
    owner, mchen, organization = setup
    repository = Fixtures.repository(organization, "platform")
    Fixtures.seeded(repository).commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
    agent, _token = Fixtures.agent(organization, mchen)
    operations = Vintage::Agents::Operations.new(agent)
    operations.submit("acme/platform", "work", "Change the app")
    review = Review.first!
    Vintage::Threads::Open.new.call(review, Revision.first!, Fixtures.author(owner), "Undo this", instruct: true)
    client = Web.signed_in_as(owner)

    Web.get(client, "/acme/reviews/1").body.should contain "refactor-bot has not connected yet. It picks this up when it connects: an agent gets its work when it calls vintage_wait_for_work."

    Agent.where(id: agent.id.not_nil!).update_all(last_seen_at: Time.utc)
    Web.get(client, "/acme/reviews/1").body.should contain "Waiting for refactor-bot to pick this up."

    Agent.where(id: agent.id.not_nil!).update_all(last_seen_at: 3.hours.ago)
    offline = Web.get(client, "/acme/reviews/1").body
    offline.should contain "refactor-bot is offline. It picks this up when it connects: an agent gets its work when it calls vintage_wait_for_work."
    offline.should contain "Last call"

    Vintage::Agents::Registry.revoke(agent, "@owner")
    Web.get(client, "/acme/reviews/1").body.should contain "refactor-bot cannot pick this up: its token was revoked."
  end
end
