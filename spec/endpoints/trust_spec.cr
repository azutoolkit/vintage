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
