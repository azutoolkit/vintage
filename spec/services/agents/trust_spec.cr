require "../../spec_helper"

private EXPECT = Vintage::Hosts::Local::EXPECT_FILE

private record Yard, organization : Organization, ana : User, ben : User, agent : Agent, repository : Repository,
  workshop : Vintage::Hosts::Workshop do
  def operations : Vintage::Agents::Operations
    Vintage::Agents::Operations.new(Agent.find!(agent.id.not_nil!))
  end
end

private def policy(after : Int32, approvals : Int32 = 0) : String
  <<-YAML
    rules:
      - name: trusted-agents
        require: {approvals: 1}
        trust: {approvals: #{approvals}, after: #{after}}
    YAML
end

# A repository that lands through Vintage, whose main greets with a typo, an agent supervised by ana, and a policy
# that trusts the agent after `after` proved landings. The local CI passes every commit unless the expect file
# names text a file lacks.
private def yard(after : Int32 = 1) : Yard
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: true)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  organization.policy = policy(after)
  organization.save!
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
  agent, _token = Fixtures.agent(organization, ana)
  Yard.new(organization, ana, ben, agent, repository, workshop)
end

# The agent changes the greeting to `word`, with a test that fails without the change; proved unless `proof` is false.
private def fix(yard : Yard, word : String, proof : Bool = true, extra : Hash(String, String?) = {} of String => String?) : Review
  files = {"src/greet.rb" => "puts \"#{word}\"\n", EXPECT => "expect src/greet.rb contains #{word}\n"} of String => String?
  yard.workshop.commit(word, "Say #{word}", files.merge(extra), from: "main")
  given = Vintage::Proofs::Change.new(proof, proof ? Vintage::Proofs.declaration("fix", [EXPECT]) : nil)
  submitted = yard.operations.submit("acme/platform", word, "Say #{word}", "Greets with #{word}.", proof: given)
  Review.find_by!(organization_id: yard.organization.id.not_nil!, number: submitted.number)
end

private def status(yard : Yard, review : Review) : Vintage::Policy::Status
  revision = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!
  Vintage::Reviews::Standing.of(yard.organization, revision).not_nil!
end

private def landed?(review : Review) : Bool
  Review.find!(review.id.not_nil!).status == Review::LANDED
end

# Lands `review` the usual way: ben approves and asks.
private def land(yard : Yard, review : Review) : String
  revision = Vintage::Landing::Queue.target(review).not_nil!
  Vintage::Reviews::Approve.give(review, revision, yard.ben) unless status(yard, review).satisfied?
  Vintage::Landing::Queue.request(yard.organization, Review.find!(review.id.not_nil!), yard.repository, "ben")
  LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LANDED).first!.landed_sha.not_nil!
end

# The organization's policy, now with `reverts: {approvals: 0}`. Only the column: the organization row held by the
# yard is older than the reviews opened since, and saving it would put its review counter back.
private def turn_on_reverts(yard : Yard) : Nil
  text = "reverts: {approvals: 0}\n" + policy(1)
  Organization.where(id: yard.organization.id.not_nil!).update_all(policy: text)
  yard.organization.policy = text
end

private def standing(yard : Yard) : Vintage::Agents::Trust::Record
  Vintage::Agents::Trust.of(yard.agent.id.not_nil!)
end

describe Vintage::Agents::Trust do
  it "lets a proved change from an agent that has earned trust land with no approval, asked by the agent" do
    yard = yard(after: 2)
    first = fix(yard, "hello")
    status(yard, first).satisfied?.should be_false
    land(yard, first)
    standing(yard).earned.should eq 1

    # One landing short of trust, the next change still waits for a person.
    second = fix(yard, "hi")
    waiting = status(yard, second)
    waiting.satisfied?.should be_false
    waiting.trusted?.should be_false
    expect_raises(Vintage::Agents::Refused, /cannot land yet/) { yard.operations.land(second.number) }
    land(yard, second)
    standing(yard).earned.should eq 2

    third = fix(yard, "hey")
    trusted = status(yard, third)
    trusted.satisfied?.should be_true
    trusted.trusted?.should be_true
    trusted.sentences.should eq ["No approval needed: the change is proved and its agent has earned trust under rule “trusted-agents”."]
    yard.operations.land(third.number)
    landed?(third).should be_true
    Approval.where(review_id: third.id.not_nil!).count.should eq 0
  end

  it "does not stretch to lines a person wrote into the change" do
    yard = yard(after: 1)
    land(yard, fix(yard, "hello"))
    change = fix(yard, "hi")
    status(yard, change).satisfied?.should be_true
    row = ConflictResolution.new(change.id.not_nil!, yard.ben.id.not_nil!, "ben")
    row.commit_sha = "a" * 40
    row.save!
    status(yard, change).satisfied?.should be_true
    row.typed = true
    row.save!
    status(yard, change).satisfied?.should be_false
  end

  it "does not count a landing that was not proved" do
    yard = yard(after: 1)
    land(yard, fix(yard, "hello", proof: false))
    standing(yard).earned.should eq 0
    status(yard, fix(yard, "hi")).trusted?.should be_false
  end

  it "takes trust away when one of the agent's landed changes is reverted, and tells its supervisor" do
    yard = yard(after: 1)
    sha = land(yard, fix(yard, "hello"))
    standing(yard).earned.should eq 1

    revert = Vintage::Landing::Revert.new(yard.organization, yard.repository).open(sha, yard.ben)
    # main is not failing, so the revert does not say it was.
    revert.why.should eq "@ben asked to take it back out of main. The change can come back as a new review."
    Vintage::Reviews::Approve.give(revert, Vintage::Landing::Queue.target(revert).not_nil!, yard.ana)
    landed?(revert).should be_true

    strike = AgentStrike.find_by!(agent_id: yard.agent.id.not_nil!)
    strike.kind.should eq AgentStrike::REVERT
    strike.sha.should eq sha
    standing(yard).earned.should eq 0
    told = Notification.where(kind: Vintage::Notify::TRUST_LOST).all.reject(&.github_user_id.==(Notification::CHANNEL))
    told.map(&.github_user_id).should eq [yard.ana.github_id]
    told.first.line.should eq "refactor-bot lost the trust it had earned: V-1 (#{sha[0, 7]}) was reverted. Its changes need their usual approvals again."

    # It earns it again from zero.
    status(yard, fix(yard, "hi")).trusted?.should be_false
  end

  it "lands a revert Vintage built with no approval when the policy says so, and still takes the trust away" do
    yard = yard(after: 1)
    sha = land(yard, fix(yard, "hello"))
    turn_on_reverts(yard)

    revert = Vintage::Landing::Revert.new(yard.organization, yard.repository).open(sha, yard.ben)
    stored = Review.find!(revert.id.not_nil!)
    stored.reverts_sha.should eq sha
    stored.revert_commit.should eq Revision.find_by!(review_id: revert.id.not_nil!, number: 1).head_sha

    landed?(revert).should be_true
    Approval.where(review_id: revert.id.not_nil!).count.should eq 0
    AgentStrike.find_by!(agent_id: yard.agent.id.not_nil!).kind.should eq AgentStrike::REVERT
  end

  it "judges a revert like any change once someone pushes onto its branch, or when Vintage did not build it" do
    yard = yard(after: 1)
    sha = land(yard, fix(yard, "hello"))
    # Opened while reverts still need an approval, so it waits; then the setting is turned on.
    revert = Vintage::Landing::Revert.new(yard.organization, yard.repository).open(sha, yard.ben)
    Vintage::Landing::Queue.cancel(Review.find!(revert.id.not_nil!), yard.repository, "ben")
    turn_on_reverts(yard)
    status(yard, Review.find!(revert.id.not_nil!)).satisfied?.should be_true
    landed?(revert).should be_false

    yard.workshop.commit(revert.source_ref.not_nil!, "And something else", {"src/other.rb" => "puts 1\n"})
    Vintage::Reviews::Submit.new.revise(Review.find!(revert.id.not_nil!), Fixtures.author(yard.ben))
    moved = status(yard, Review.find!(revert.id.not_nil!))
    moved.satisfied?.should be_false
    moved.requirements.waived_by.should be_nil

    # A branch named like a revert, opened by a person, is a change like any other.
    yard.workshop.commit("vintage/revert/0123456789ab", "Not a revert", {"src/greet.rb" => "puts \"yo\"\n"}, from: "main")
    posing = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ben), "Posing", "vintage/revert/0123456789ab").review
    Review.find!(posing.id.not_nil!).revert_commit.should be_nil
    status(yard, Review.find!(posing.id.not_nil!)).satisfied?.should be_false
  end

  it "strikes the agent when the default branch goes red on a change it landed alone, and nobody after a batch" do
    yard = yard(after: 1)
    sha = land(yard, fix(yard, "hello"))
    Vintage::Agents::Trust.red(yard.repository, sha)
    AgentStrike.find_by!(agent_id: yard.agent.id.not_nil!).kind.should eq AgentStrike::RED

    AgentStrike.where(agent_id: yard.agent.id.not_nil!).delete_all
    entry = LandingEntry.find_by!(landed_sha: sha)
    other = LandingEntry.new(entry.organization_id, entry.repository_id, entry.review_id, entry.revision_id, "ben")
    other.batch_id = entry.batch_id
    other.save!
    Vintage::Agents::Trust.red(yard.repository, sha)
    AgentStrike.where(agent_id: yard.agent.id.not_nil!).count.should eq 0
  end

  it "never relaxes a change of high risk, a person's change or a team's approvals" do
    yard = yard(after: 1)
    land(yard, fix(yard, "hello"))

    risky = fix(yard, "hi", extra: {"src/auth/session.rb" => "def sign_in(password)\n  password == ENV[\"SECRET\"]\nend\n"})
    Revision.where(review_id: risky.id.not_nil!).order(number: :desc).first!.risk.should eq "high"
    status(yard, risky).trusted?.should be_false

    yard.workshop.commit("person", "Say hey", {"src/greet.rb" => "puts \"hey\"\n"}, from: "main")
    person = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ben), "Say hey", "person").review
    status(yard, person).trusted?.should be_false

    files = [Vintage::Policy::Engine::Subject.new("src/greet.rb", ["internal_logic"], 1)]
    teamed = Vintage::Policy::Document.parse("rules:\n  - name: t\n    require: {team: core, approvals: 1}\n    trust: {approvals: 0, after: 1}\n") rescue nil
    teamed.should be_nil
    raised = Vintage::Policy::Engine.evaluate(Vintage::Policy::Document.parse(policy(1)),
      Vintage::Policy::Document.parse("rules:\n  - name: two\n    require: {approvals: 2}\n", repository: true), files)
    raised.trust.should be_nil
  end
end

describe Vintage::Policy::Document do
  it "reads a rule's trust, and refuses it where it would loosen what it must not" do
    rule = Vintage::Policy::Document.parse(policy(5)).rules.first
    rule.trust.should eq Vintage::Policy::Trust.new(0, 5)

    expect_raises(Vintage::Policy::Invalid, /a repository policy cannot relax a rule/) do
      Vintage::Policy::Document.parse(policy(5), repository: true)
    end
    expect_raises(Vintage::Policy::Invalid, /a team's approvals are never relaxed/) do
      Vintage::Policy::Document.parse("rules:\n  - name: t\n    require: {team: core}\n    trust: {approvals: 0, after: 1}\n")
    end
    expect_raises(Vintage::Policy::Invalid, /from 0 to 0, fewer than the rule asks/) do
      Vintage::Policy::Document.parse(policy(5, approvals: 1))
    end
    expect_raises(Vintage::Policy::Invalid, /“after” of “trust” of rule “trusted-agents” must be a number from 1 to 100/) do
      Vintage::Policy::Document.parse(policy(0))
    end
    expect_raises(Vintage::Policy::Invalid, /a key Vintage does not know: “soon”/) do
      Vintage::Policy::Document.parse("rules:\n  - name: t\n    require: {approvals: 1}\n    trust: {approvals: 0, after: 1, soon: true}\n")
    end

    files = [Vintage::Policy::Engine::Subject.new("src/greet.rb", ["internal_logic"], 1)]
    Vintage::Policy::Engine.evaluate(Vintage::Policy::Document.parse(policy(5)), nil, files).trust
      .should eq Vintage::Policy::TrustNeed.new("trusted-agents", 0, 5)
  end
end

describe "Vintage::Agents::Trust and the intent check" do
  it "gives no trust to a change that does more than its review says, until the review says it" do
    yard = yard(after: 1)
    land(yard, fix(yard, "hello"))

    files = {"src/greet.rb" => "puts \"hi\"\n", EXPECT => "expect src/greet.rb contains hi\n"} of String => String?
    yard.workshop.commit("hi", "Say hi", files, from: "main")
    given = Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [EXPECT]))
    submitted = yard.operations.submit("acme/platform", "hi", "Fix typo", "Fixes a typo.", proof: given)
    review = Review.find_by!(organization_id: yard.organization.id.not_nil!, number: submitted.number)
    status(yard, review).trusted?.should be_false
    yard.operations.feedback(review.number).intent.not_nil!.findings.map(&.path).should eq ["src/greet.rb"]

    yard.operations.submit(review: review.number, title: "Say hi", intent: "Greets with hi.")
    status(yard, review).trusted?.should be_true
    yard.operations.feedback(review.number).intent.not_nil!.findings.should be_empty
  end
end
