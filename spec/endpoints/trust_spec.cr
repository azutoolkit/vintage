require "../spec_helper"
require "../support/web"

private EXPECT = Vintage::Hosts::Local::EXPECT_FILE

private record Scene, organization : Organization, olga : User, ana : User, ben : User, agent : Agent,
  repository : Repository, workshop : Vintage::Hosts::Workshop do
  def operations : Vintage::Agents::Operations
    Vintage::Agents::Operations.new(Agent.find!(agent.id.not_nil!))
  end
end

# acme/platform, whose policy trusts an agent after one proved landing; olga owns acme, ana supervises the agent.
private def scene : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  olga, ana, ben = Fixtures.user("olga"), Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], admins: [olga], repositories: ["platform"])
  organization.policy = "rules:\n  - name: trusted-agents\n    require: {approvals: 1}\n    trust: {approvals: 0, after: 1}\n"
  organization.save!
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
  agent, _token = Fixtures.agent(organization, ana)
  Scene.new(organization, olga, ana, ben, agent, repository, workshop)
end

private def fix(scene : Scene, word : String) : Int32
  scene.workshop.commit(word, "Say #{word}", {"src/greet.rb" => "puts \"#{word}\"\n", EXPECT => "expect src/greet.rb contains #{word}\n"}, from: "main")
  scene.operations.submit("acme/platform", word, "Say #{word}", "Greets with #{word}.",
    proof: Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [EXPECT]))).number
end

describe "earned trust on the pages" do
  it "shows what an agent has earned, lets a trusted change land on its own, and lets its supervisor withdraw the trust" do
    scene = scene()
    first = Review.find_by!(number: fix(scene, "hello"))
    agent_page = "/acme/settings/agents?agent=refactor-bot"
    Web.get(Web.signed_in_as(scene.olga), agent_page).body.should contain "0 of 1 proved landings to earn trust under rule “trusted-agents”."
    scene.operations.feedback(first.number).trust.not_nil!.applies.should be_false

    Vintage::Reviews::Approve.give(first, Vintage::Landing::Queue.target(first).not_nil!, scene.ben)
    scene.operations.land(first.number)
    Review.find!(first.id.not_nil!).status.should eq Review::LANDED

    olga = Web.signed_in_as(scene.olga)
    shown = Web.get(olga, agent_page).body
    shown.should contain "Trusted under rule “trusted-agents”: 1 proved change landed since its last strike."
    shown.should contain "need no approval from that rule"

    second = fix(scene, "hi")
    feedback = scene.operations.feedback(second).trust.not_nil!
    {feedback.earned, feedback.needed, feedback.trusted, feedback.applies}.should eq({1, 1, true, true})
    Web.get(olga, "/acme/reviews/#{second}").body
      .should contain "No approval needed: the change is proved and its agent has earned trust under rule “trusted-agents”."
    scene.operations.land(second)
    Review.find_by!(number: second).status.should eq Review::LANDED
    Web.get(olga, "/acme/insights").body.should contain %(<span class="strong">1</span> landed on trust)

    # Only an owner or the supervisor may take the trust away.
    ben = Web.signed_in_as(scene.ben)
    Web.get(ben, agent_page).body.should_not contain "Withdraw trust"
    Web.post(ben, "/acme/settings/agents/refactor-bot/trust/withdraw", {} of String => String).status_code.should eq 403
    ana = Web.signed_in_as(scene.ana)
    Web.get(ana, agent_page).body.should contain "Withdraw trust"
    withdrawn = Web.post(ana, "/acme/settings/agents/refactor-bot/trust/withdraw", {} of String => String)
    withdrawn.status_code.should eq 303
    withdrawn.location.should eq agent_page
    after = Web.get(ana, agent_page).body
    after.should contain "Withdrawn by @ana"
    after.should contain "0 of 1 proved landings"
    Web.get(ana, "/acme/reviews/#{fix(scene, "hey")}").body.should_not contain "No approval needed"
  end
end

describe "reverting a landed review" do
  it "offers Revert on a landed review, and its landing takes the agent's trust away and tells its supervisor" do
    scene = scene()
    first = Review.find_by!(number: fix(scene, "hello"))
    Vintage::Reviews::Approve.give(first, Vintage::Landing::Queue.target(first).not_nil!, scene.ben)
    scene.operations.land(first.number)
    second = fix(scene, "hi")
    scene.operations.land(second)
    landed = LandingEntry.find_by!(review_id: Review.find_by!(number: second).id.not_nil!, state: LandingEntry::LANDED).landed_sha.not_nil!

    ben = Web.signed_in_as(scene.ben)
    page = Web.get(ben, "/acme/reviews/#{second}").body
    page.should contain %(<span class="chip ok">No approval needed</span>)
    page.should contain "earned trust"
    page.should_not contain "Anyone with write access"
    page.should contain %(name="sha" value="#{landed}")
    # An open review offers no revert.
    Web.get(ben, "/acme/reviews/#{fix(scene, "hey")}").body.should_not contain "/landing/platform/reverts"

    reverted = Web.post(ben, "/acme/landing/platform/reverts", {"sha" => landed})
    reverted.status_code.should eq 303
    revert = Review.find_by!(source_ref: "vintage/revert/#{landed[0, 12]}")
    reverted.location.should eq "/acme/reviews/#{revert.number}"
    Vintage::Reviews::Approve.give(revert, Vintage::Landing::Queue.target(revert).not_nil!, scene.olga)
    Review.find!(revert.id.not_nil!).status.should eq Review::LANDED

    AgentStrike.find_by!(agent_id: scene.agent.id.not_nil!).kind.should eq AgentStrike::REVERT
    for_you = Web.get(Web.signed_in_as(scene.ana), "/acme/for-you").body
    for_you.should contain "Trust lost"
    for_you.should contain "V-#{second} (#{landed[0, 7]}) was reverted"
    Web.get(Web.signed_in_as(scene.olga), "/acme/settings/agents?agent=refactor-bot").body.should contain "0 of 1 proved landings"
  end

  it "lands a revert with no approval when the policy's reverts setting says so, and says why" do
    scene = scene()
    policy = "reverts: {approvals: 0}\n" + scene.organization.policy.not_nil!
    Organization.where(id: scene.organization.id.not_nil!).update_all(policy: policy)
    first = Review.find_by!(number: fix(scene, "hello"))
    Vintage::Reviews::Approve.give(first, Vintage::Landing::Queue.target(first).not_nil!, scene.ben)
    scene.operations.land(first.number)
    landed = LandingEntry.find_by!(review_id: first.id.not_nil!, state: LandingEntry::LANDED).landed_sha.not_nil!

    ben = Web.signed_in_as(scene.ben)
    Web.post(ben, "/acme/landing/platform/reverts", {"sha" => landed}).status_code.should eq 303
    revert = Review.find_by!(source_ref: "vintage/revert/#{landed[0, 12]}")
    Review.find!(revert.id.not_nil!).status.should eq Review::LANDED
    Approval.where(review_id: revert.id.not_nil!).count.should eq 0

    page = Web.get(ben, "/acme/reviews/#{revert.number}").body
    page.should contain "Vintage built this revert. The policy's <span class=\"mono\">reverts</span> setting asks for no approval"

    settings = Web.get(Web.signed_in_as(scene.olga), "/acme/settings/policy").body
    settings.should contain "No approval from anyone with write access; teams still apply"
  end
end
