require "../../spec_helper"

AGENT_REVIEW_POLICY = <<-YAML
  rules:
    - name: agent-reviewed
      require:
        approvals: 1
        agent_review: 1
  YAML

# An organization whose policy lets one reviewer agent's approval count; refactor-bot (supervised by mchen) writes
# the change, review-bot (supervised by jonas) may review it, twin-bot answers to mchen too.
private record Yard, organization : Organization, mchen : User, jonas : User, author : Agent, reviewer : Agent,
  twin : Agent, repository : Repository, workshop : Vintage::Hosts::Workshop do
  def ops(agent : Agent) : Vintage::Agents::Operations
    Vintage::Agents::Operations.new(Agent.find!(agent.id.not_nil!))
  end
end

private def yard(policy : String = AGENT_REVIEW_POLICY) : Yard
  mchen = Fixtures.user("mchen")
  jonas = Fixtures.user("jonas")
  organization = Fixtures.organization("acme", members: [mchen, jonas], repositories: ["platform", "docs"])
  Organization.where(id: organization.id.not_nil!).update_all(policy: policy)
  organization = Organization.find!(organization.id.not_nil!)
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line six" : "line #{n}" }.join("\n") + "\n"}, from: "main")
  author, _ = Fixtures.agent(organization, mchen)
  reviewer, _ = Fixtures.agent(organization, jonas, "review-bot")
  twin, _ = Fixtures.agent(organization, mchen, "twin-bot")
  Yard.new(organization, mchen, jonas, author, reviewer, twin, repository, workshop)
end

private def opened(yard : Yard) : Review
  submitted = yard.ops(yard.author).submit("acme/platform", "work", "Rename line six", "Line six is spelled out.")
  Review.find_by!(organization_id: yard.organization.id.not_nil!, number: submitted.number)
end

private def latest(review : Review) : Revision
  Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!
end

describe Vintage::Agents::Reviewers do
  it "asks an independent agent when the policy says agent_review, and only that one" do
    yard = yard()
    review = opened(yard)

    tasks = Vintage::Agents::Reviewers.live(review)
    tasks.size.should eq 1
    tasks.first.agent_id.should eq yard.reviewer.id
    tasks.first.kind.should eq AgentTask::REVIEW
    tasks.first.requested_by.should eq "policy:agent-reviewed"
    Vintage::Agents::Reviewers.asker(tasks.first).should eq "rule “agent-reviewed”"

    # A new revision does not ask again while the review is being reviewed.
    yard.workshop.commit("work", "More", {"src/app.rb" => "line one\n"})
    yard.ops(yard.author).submit(review: review.number, head: "work")
    Vintage::Agents::Reviewers.live(review).size.should eq 1
  end

  it "never lets the author, an agent of the same person or of the person who wrote it review" do
    yard = yard()
    review = opened(yard)

    Vintage::Agents::Reviewers.refusal(review, yard.author).to_s.should contain "opened V-1"
    Vintage::Agents::Reviewers.refusal(review, yard.twin).to_s.should contain "answer to the same person, @mchen"
    Vintage::Agents::Reviewers.refusal(review, yard.reviewer).should be_nil

    narrow, _ = Fixtures.agent(yard.organization, yard.jonas, "docs-bot", repositories: ["docs"])
    Vintage::Agents::Reviewers.refusal(review, narrow).to_s.should contain "not given this repository"
    Vintage::Agents::Registry.revoke(yard.reviewer, "@spec")
    Vintage::Agents::Reviewers.refusal(review, Agent.find!(yard.reviewer.id.not_nil!)).to_s.should contain "revoked"

    # jonas wrote this one: his own agent may not review it.
    yard.workshop.commit("mine", "Mine", {"src/app.rb" => "mine\n"}, from: "main")
    own = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.jonas), "Mine", "mine").review
    fresh, _ = Fixtures.agent(yard.organization, yard.jonas, "jonas-bot")
    Vintage::Agents::Reviewers.refusal(own, fresh).to_s.should contain "who wrote V-2"
    Vintage::Agents::Reviewers.refusal(own, yard.twin).should be_nil
    Vintage::Agents::Reviewers.eligible(own).map(&.name).should eq ["refactor-bot", "twin-bot"]

    expect_raises(Vintage::Agents::Refused, /answer to the same person/) do
      Vintage::Agents::Reviewers.request(review, yard.twin, "jonas")
    end
  end

  it "picks the eligible agent with the fewest reviews, and stops asking after three" do
    yard = yard()
    other, _ = Fixtures.agent(yard.organization, yard.jonas, "second-bot")
    review = opened(yard)
    Vintage::Agents::Reviewers.live(review).first.agent_id.should eq yard.reviewer.id
    # review-bot is busy now, so the next pick is second-bot.
    Vintage::Agents::Reviewers.pick(review).try(&.id).should eq other.id

    requirements = Vintage::Policy::Requirements.read(latest(review).requirements).not_nil!
    Vintage::Agents::Reviewers.live(review).each { |task| Vintage::Agents::Reviewers.cancel(review, task, "jonas") }
    2.times do
      task = Vintage::Agents::Reviewers.consider(review, latest(review), requirements).not_nil!
      Vintage::Agents::Reviewers.cancel(review, task, "jonas")
    end
    Vintage::Agents::Reviewers.consider(review, latest(review), requirements).should be_nil
    # A person may still ask.
    Vintage::Agents::Reviewers.request(review, other, "jonas").requested_by.should eq "jonas"
  end

  it "takes the reviewer through the diff, a thread and a verdict that counts for the policy" do
    yard = yard()
    review = opened(yard)
    reviewer = yard.ops(yard.reviewer)

    work = reviewer.work
    task = work.task.not_nil!
    task.kind.should eq AgentTask::REVIEW
    work.message.should contain "vintage_give_verdict"

    diff = reviewer.diff(review.number)
    diff.files.map(&.path).should eq ["src/app.rb"]
    diff.files.first.hunks.flat_map(&.lines).any? { |line| line.kind == "+" && line.new == 6 && line.text == "line six" }.should be_true
    expect_raises(Vintage::Agents::Missing) { reviewer.diff(review.number, "nope.rb") }

    opened = reviewer.open_thread(review.number, "Spell it Six", "src/app.rb", 6)
    ReviewThread.find!(opened.thread).agent_id.should eq yard.reviewer.id
    expect_raises(Vintage::Agents::Refused, /not part of/) { reviewer.open_thread(review.number, "Here?", "src/app.rb", 400) }
    # The author agent, holding no review task, may not open threads this way.
    expect_raises(Vintage::Agents::Refused, /Nobody asked you/) { yard.ops(yard.author).open_thread(review.number, "Me", "src/app.rb", 6) }
    # The reviewer may answer in its own thread.
    reviewer.reply(opened.thread, "Or leave it lower case.").ok.should be_true

    head = diff.head_sha
    expect_raises(Vintage::Agents::Refused, /is now at v1/) { reviewer.give_verdict(review.number, "approve", "Fine.", "0000000") }
    expect_raises(Vintage::Agents::Refused, /`verdict` is one of/) { reviewer.give_verdict(review.number, "lgtm", "Fine.", head) }
    expect_raises(Vintage::Agents::Refused, /summary/) { reviewer.give_verdict(review.number, "approve", " ", head) }

    feedback = yard.ops(yard.author).feedback(review.number)
    feedback.policy.satisfied.should be_false

    done = reviewer.give_verdict(review.number, "approve", "Line six reads well now.", head[0, 12])
    done.message.should contain "It counts for the policy"
    AgentTask.find!(task.id).state.should eq AgentTask::DONE

    feedback = yard.ops(yard.author).feedback(review.number)
    feedback.policy.satisfied.should be_true
    feedback.agent_reviews.map { |info| {info.agent, info.verdict, info.counted} }.should eq [{"review-bot", "approve", true}]
    Vintage::Reviews::Standing.of(yard.organization, latest(review)).not_nil!.lines.first.sentence.should eq "Approved by agent review-bot."
    Notification.where(kind: Vintage::Notify::AGENT_REVIEWED, github_user_id: yard.mchen.github_id.not_nil!).count.should eq 1

    # A task can be answered only once; a reviewer with no live task gives no verdict.
    expect_raises(Vintage::Agents::Refused, /Nobody asked you/) { reviewer.give_verdict(review.number, "approve", "Again.", head) }
    # The review stays its author's: the reviewer cannot answer the task with a revision of it.
    expect_raises(Vintage::Agents::Refused, /opened by refactor-bot/) do
      yard.ops(yard.reviewer).submit(review: review.number, answers: [task.id])
    end
  end

  it "hands the reviewer's threads to the author as instructions when it asks for changes" do
    yard = yard()
    review = opened(yard)
    reviewer = yard.ops(yard.reviewer)
    reviewer.work
    head = reviewer.diff(review.number).head_sha
    thread = reviewer.open_thread(review.number, "Spell it Six", "src/app.rb", 6).thread

    reviewer.give_verdict(review.number, "changes", "One line to fix.", head).message.should contain "1 of your threads went to refactor-bot"
    instruction = AgentTask.where(thread_id: thread, agent_id: yard.author.id.not_nil!).first!
    instruction.kind.should eq AgentTask::INSTRUCTION
    Comment.where(thread_id: thread).order(id: :asc).first!.instruction.should be_true
    yard.ops(yard.author).work.task.not_nil!.id.should eq instruction.id
    Vintage::Reviews::Standing.of(yard.organization, latest(review)).not_nil!.satisfied?.should be_false
  end

  it "does not count an agent's approval on a person's change, a change of high risk, or without agent_review" do
    yard = yard()
    review = opened(yard)
    revision = latest(review)
    Vintage::Agents::Reviewers.counts?(review, revision).should be_true
    revision.risk = "high"
    Vintage::Agents::Reviewers.counts?(review, revision).should be_false
    revision.risk = "medium"
    revision.intent_findings = [Vintage::Intent::Finding.new("src/app.rb", "internal_logic", "Beyond.")].to_json
    Vintage::Agents::Reviewers.counts?(review, revision).should be_false

    yard.workshop.commit("mine", "Mine", {"src/app.rb" => "mine\n"}, from: "main")
    person = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.jonas), "Mine", "mine").review
    Vintage::Agents::Reviewers.counts?(person, latest(person)).should be_false
    # A person's change is not handed out by the policy either.
    Vintage::Agents::Reviewers.live(person).should be_empty
  end

  it "shows an agent's approval without counting it when no rule says agent_review" do
    plain = yard("default:\n  approvals: 1\n")
    other = opened(plain)
    Vintage::Agents::Reviewers.live(other).should be_empty
    Vintage::Agents::Reviewers.request(other, plain.reviewer, "jonas")
    reviewer = plain.ops(plain.reviewer)
    head = reviewer.diff(other.number).head_sha
    reviewer.give_verdict(other.number, "approve", "Fine.", head).message.should contain "does not count it"
    Vintage::Reviews::Standing.of(plain.organization, latest(other)).not_nil!.satisfied?.should be_false
  end
end
