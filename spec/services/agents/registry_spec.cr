require "../../spec_helper"

private def setup
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform", "docs"])
  member = Membership.find_by!(organization_id: organization.id.not_nil!, login: "mchen")
  {organization, member}
end

describe Vintage::Agents::Registry do
  it "makes an agent whose token is kept only as a digest" do
    organization, member = setup
    created = Vintage::Agents::Registry.create(organization, "@owner", "Refactor-Bot", member)

    created.agent.name.should eq "refactor-bot"
    created.agent.supervisor_login.should eq "mchen"
    created.agent.all_repositories.should be_true
    created.token.should match(/\Avtg_[A-Za-z0-9_-]{43}\z/)
    stored = Agent.find!(created.agent.id.not_nil!)
    stored.token_digest.should eq Vintage::Agents::Token.digest(created.token)
    stored.token_digest.should_not contain created.token.lchop("vtg_")
    stored.token_hint.should eq created.token[-4..]

    Vintage::Agents::Registry.authenticate(created.token).try(&.id).should eq stored.id
    Vintage::Agents::Registry.authenticate(Vintage::Agents::Token.generate).should be_nil
    Vintage::Agents::Registry.authenticate("vtg_short").should be_nil
    Vintage::Agents::Registry.authenticate(stored.token_digest).should be_nil
  end

  it "refuses a name that is malformed, reserved or taken in the organization" do
    organization, member = setup
    Vintage::Agents::Registry.create(organization, "@owner", "docs-bot", member)

    ["a", "Docs Bot", "-docs", "docs_bot", "x" * 40, "admin", "docs-bot"].each do |name|
      expect_raises(Vintage::Agents::Refused) { Vintage::Agents::Registry.create(organization, "@owner", name, member) }
    end
    Agent.where(organization_id: organization.id.not_nil!).count.should eq 1

    other = Fixtures.organization("globex", members: [Fixtures.user("ana")])
    ana = Membership.find_by!(organization_id: other.id.not_nil!, login: "ana")
    Vintage::Agents::Registry.create(other, "@owner", "docs-bot", ana).agent.organization_id.should eq other.id
    # A supervisor is a member of the agent's own organization.
    expect_raises(Vintage::Agents::Refused) { Vintage::Agents::Registry.create(organization, "@owner", "second", ana) }
  end

  it "gives an agent the chosen repositories and no other" do
    organization, member = setup
    docs = Fixtures.repository(organization, "docs")
    platform = Fixtures.repository(organization, "platform")
    agent = Vintage::Agents::Registry.create(organization, "@owner", "docs-bot", member, [docs.id.not_nil!]).agent

    Vintage::Agents::Registry.repositories(agent).map(&.name).should eq ["docs"]
    Vintage::Agents::Registry.may_use?(agent, docs).should be_true
    Vintage::Agents::Registry.may_use?(agent, platform).should be_false

    Vintage::Agents::Registry.update(agent, "@owner", member, nil)
    everywhere = Agent.find!(agent.id.not_nil!)
    Vintage::Agents::Registry.repositories(everywhere).map(&.name).should eq ["docs", "platform"]
    Vintage::Agents::Registry.may_use?(everywhere, platform).should be_true

    foreign = Fixtures.organization("globex", repositories: ["secret"])
    secret = Fixtures.repository(foreign, "secret")
    Vintage::Agents::Registry.may_use?(everywhere, secret).should be_false
    expect_raises(Vintage::Agents::Refused) { Vintage::Agents::Registry.create(organization, "@owner", "spy", member, [secret.id.not_nil!]) }
    expect_raises(Vintage::Agents::Refused) { Vintage::Agents::Registry.create(organization, "@owner", "none", member, [] of Int64) }
    Agent.where(organization_id: organization.id.not_nil!).count.should eq 1
  end

  it "replaces a token at once, and revokes one for good until it is replaced" do
    organization, member = setup
    created = Vintage::Agents::Registry.create(organization, "@owner", "docs-bot", member)

    second = Vintage::Agents::Registry.rotate(created.agent, "@owner")
    second.should_not eq created.token
    Vintage::Agents::Registry.authenticate(created.token).should be_nil
    Vintage::Agents::Registry.authenticate(second).should_not be_nil

    Vintage::Agents::Registry.revoke(created.agent, "@owner")
    Vintage::Agents::Registry.authenticate(second).should be_nil
    Agent.find!(created.agent.id.not_nil!).revoked_at.should_not be_nil

    third = Vintage::Agents::Registry.rotate(created.agent, "@owner")
    Vintage::Agents::Registry.authenticate(second).should be_nil
    Vintage::Agents::Registry.authenticate(third).try(&.active?).should be_true
  end

  it "notes when the agent called, without a write for every call" do
    organization, member = setup
    agent = Vintage::Agents::Registry.create(organization, "@owner", "docs-bot", member).agent
    start = Time.utc(2026, 12, 19, 9, 0, 0)
    agent.online?(start).should be_false

    Vintage::Agents::Registry.seen(agent, "claude-code 2.1\u0007\n", start)
    Agent.find!(agent.id.not_nil!).last_seen_at.should eq start
    Agent.find!(agent.id.not_nil!).client.should eq "claude-code 2.1"

    Vintage::Agents::Registry.seen(agent, nil, start + 10.seconds)
    Agent.find!(agent.id.not_nil!).last_seen_at.should eq start

    Vintage::Agents::Registry.seen(agent, nil, start + 30.seconds)
    stored = Agent.find!(agent.id.not_nil!)
    stored.last_seen_at.should eq start + 30.seconds
    stored.online?(start + 1.minute).should be_true
    stored.online?(start + 10.minutes).should be_false
  end
end
