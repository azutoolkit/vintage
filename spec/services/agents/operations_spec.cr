require "../../spec_helper"

private record World, organization : Organization, mchen : User, jonas : User, agent : Agent, repository : Repository,
  workshop : Vintage::Hosts::Workshop do
  def operations : Vintage::Agents::Operations
    Vintage::Agents::Operations.new(Agent.find!(agent.id.not_nil!))
  end
end

# The local host, which notes how the newest review says it proves itself each time its repository is fetched.
private class ProofWatcher < Vintage::Hosts::Host
  getter seen = [] of String?

  def initialize(@host : Vintage::Hosts::Host)
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @seen << Review.where(repository_id: repository.id.not_nil!).order(id: :desc).first?.try(&.proof_kind)
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    @host.permission(organization, repository, login)
  end

  def speculated(repository : Repository, mirror : Vintage::Git::Mirror, sha : String) : Nil
    @host.speculated(repository, mirror, sha)
  end
end

private def world(repositories : Array(String)? = nil) : World
  mchen = Fixtures.user("mchen")
  jonas = Fixtures.user("jonas")
  organization = Fixtures.organization("acme", members: [mchen, jonas], repositories: ["platform", "docs"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("work", "Change", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line six" : "line #{n}" }.join("\n") + "\n"}, from: "main")
  agent, _token = Fixtures.agent(organization, mchen, repositories: repositories)
  World.new(organization, mchen, jonas, agent, repository, workshop)
end

private def opened(world : World) : Review
  submitted = world.operations.submit("acme/platform", "work", "Rename line six", "Line six is spelled out.", "It read badly.",
    [Vintage::Reviews::Claims::Input.new("Line six is spelled out", "src/app.rb", 6)])
  Review.find_by!(organization_id: world.organization.id.not_nil!, number: submitted.number)
end

private def instruct(world : World, review : Review, text = "Spell it Six, with a capital") : ReviewThread
  revision = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!
  Vintage::Threads::Open.new.call(review, revision, Fixtures.author(world.jonas), text, "src/app.rb", "new", 6, instruct: true)
end

describe Vintage::Agents::Operations do
  it "opens a review in the agent's name, with what it says the change does" do
    world = world()
    submitted = world.operations.submit("acme/platform", "work", "Rename line six", "Line six is spelled out.", "It read badly.",
      [Vintage::Reviews::Claims::Input.new("Line six is spelled out", "src/app.rb", 6)])

    submitted.review.should eq "V-1"
    submitted.revision.should eq 1
    submitted.url.should end_with "/acme/reviews/1"
    review = Review.find_by!(number: 1)
    review.author_kind.should eq Review::AGENT
    review.author_name.should eq "refactor-bot"
    review.agent_id.should eq world.agent.id
    Claim.where(review_id: review.id.not_nil!).count.should eq 1

    feedback = world.operations.feedback(1)
    feedback.author.should eq "refactor-bot"
    feedback.revision.try(&.state).should eq "ready"
    feedback.policy.satisfied.should be_false
    feedback.policy.needs.join.should contain "1 approval"
    feedback.landing.state.should eq "not_requested"
    feedback.threads.should be_empty
  end

  it "refuses a repository the agent was not given, and a branch that is not there" do
    world = world(["docs"])
    expect_raises(Vintage::Agents::Missing, "acme/platform is not a repository you were given") do
      world.operations.submit("acme/platform", "work", "Rename line six")
    end
    expect_raises(Vintage::Agents::Refused, /Name the repository/) { world.operations.submit("", "work", "Rename") }
    Review.count.should eq 0

    wide, _token = Fixtures.agent(world.organization, world.mchen, "wide-bot")
    everywhere = Vintage::Agents::Operations.new(wide)
    expect_raises(Vintage::Agents::Refused) { everywhere.submit("acme/platform", "work", "") }
    expect_raises(Vintage::Agents::Refused) { everywhere.submit("acme/platform", "not a branch", "Rename") }
    Review.count.should eq 0

    # A branch that was never pushed is found out when Vintage fetches it: the agent reads why in the feedback.
    everywhere.submit("acme/platform", "no-such-branch", "Rename").review.should eq "V-1"
    unread = everywhere.feedback(1).revision.not_nil!
    unread.state.should eq "failed"
    unread.error.to_s.should contain "no-such-branch"
    everywhere.feedback(1).policy.state.should eq "unknown"
  end

  it "carries an instruction from the thread to the agent and back as a new revision" do
    world = world()
    review = opened(world)
    world.operations.work.task.should be_nil
    thread = instruct(world, review)

    work = world.operations.work
    task = work.task.not_nil!
    task.kind.should eq "instruction"
    task.review.should eq "V-1"
    task.repository.should eq "acme/platform"
    task.branch.should eq "work"
    task.thread.should eq thread.id
    task.path.should eq "src/app.rb"
    task.line.should eq 6
    task.snippet.should eq "line six"
    task.instruction.should eq "Spell it Six, with a capital"
    task.asked_by.should eq "jonas"
    task.attempt.should eq 1
    task.attempts_allowed.should eq 3
    task.resumed.should be_false

    # Asking again gives back the task it holds, not a second one.
    again = world.operations.work.task.not_nil!
    again.id.should eq task.id
    again.resumed.should be_true

    world.operations.progress(task.id, "Renaming it").ok.should be_true
    AgentTask.find!(task.id).progress.should eq "Renaming it"

    world.workshop.commit("work", "Capital", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line Six" : "line #{n}" }.join("\n") + "\n"})
    submitted = world.operations.submit(head: "work", review: 1, answers: [task.id])
    submitted.revision.should eq 2
    submitted.tasks_answered.should eq [task.id]

    done = AgentTask.find!(task.id)
    done.state.should eq AgentTask::DONE
    done.result_revision_id.should eq Revision.find_by!(review_id: review.id.not_nil!, number: 2).id
    listed = world.operations.feedback(1).threads.first
    listed.task_state.should eq "done"
    listed.comments.first.instruction.should be_true
    world.operations.work.task.should be_nil
  end

  # Seen on the first live run: an instruction renamed a method, and the review, its pull request and the
  # commit that landed still described the old one, because a revision could not say what the change is now.
  it "lets a revision say what the change is now, and keeps what it does not mention" do
    world = world()
    review = opened(world)
    task = (instruct(world, review); world.operations.work.task.not_nil!)
    world.workshop.commit("work", "Capital", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line Six" : "line #{n}" }.join("\n") + "\n"})

    submitted = world.operations.submit(head: "work", review: 1, answers: [task.id], title: "Capitalize line six",
      intent: "Line six reads Six, with a capital.", claims: [Vintage::Reviews::Claims::Input.new("Line six has a capital", "src/app.rb", 6)])

    submitted.revision.should eq 2
    submitted.message.should contain "what you now say about it"
    review = Review.find!(review.id.not_nil!)
    review.title.should eq "Capitalize line six"
    review.intent.should eq "Line six reads Six, with a capital."
    review.why.should eq "It read badly."
    Claim.where(review_id: review.id.not_nil!).order(position: :asc).all.map(&.body).should eq ["Line six has a capital"]

    world.workshop.commit("work", "Again", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line SIX" : "line #{n}" }.join("\n") + "\n"})
    world.operations.submit(head: "work", review: 1).message.should_not contain "what you now say"
    review = Review.find!(review.id.not_nil!)
    review.title.should eq "Capitalize line six"
    Claim.where(review_id: review.id.not_nil!).count.should eq 1

    expect_raises(Vintage::Agents::Refused, /Keep the title under/) do
      world.operations.submit(head: "work", review: 1, title: "x" * 300)
    end
  end

  # Seen on the first live run: Vintage noticed the agent's push before the agent submitted it, and the one
  # commit became v2 and a failed v3. With webhooks the notice comes first as a rule.
  it "gives the agent the revision Vintage had already noticed for the same commit" do
    world = world()
    review = opened(world)
    task = (instruct(world, review); world.operations.work.task.not_nil!)
    tip = world.workshop.commit("work", "Capital", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line Six" : "line #{n}" }.join("\n") + "\n"})
    # What polling and a push webhook do with a branch that moved.
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Vintage::Reviews::Author.new(Review::USER, "github"), tip)

    submitted = world.operations.submit(head: "work", review: 1, answers: [task.id], title: "Capitalize line six")

    revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    revisions.map(&.state).should eq [Revision::READY, Revision::READY]
    revisions.last.head_sha.should eq tip
    revisions.last.author_name.should eq world.agent.name
    submitted.revision.should eq 2
    review = Review.find!(review.id.not_nil!)
    review.revision_count.should eq 2
    review.title.should eq "Capitalize line six"
    AgentTask.find!(task.id).result_revision_id.should eq revisions.last.id
  end

  # Seen on the first real run of the model check: the worker had read the noticed push, the agent submitted
  # the branch, and the reply promised a v3 that then turned out to be v2 again.
  it "does not promise a revision number while the branch may still be the commit Vintage noticed" do
    world = world()
    review = opened(world)
    tip = world.workshop.commit("work", "Capital", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line Six" : "line #{n}" }.join("\n") + "\n"})
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Vintage::Reviews::Author.new(Review::USER, "github"), tip)

    Vintage::Background.inline = false
    submitted = begin
      world.operations.submit(head: "work", review: 1, intent: "Line six reads Six.")
    ensure
      Vintage::Background.inline = true
    end

    submitted.revision.should eq 2
    submitted.message.should contain "it stays v2 if the branch has not moved since, and becomes v3 if it has"
    submitted.message.should_not contain "Added v3"
  end

  it "joins a noticed revision that is still being read, and says what the change is now" do
    world = world()
    review = opened(world)
    task = (instruct(world, review); world.operations.work.task.not_nil!)
    tip = world.workshop.commit("work", "Capital", {"src/app.rb" => (1..12).map { |n| n == 6 ? "line Six" : "line #{n}" }.join("\n") + "\n"})
    noticed = Revision.new(review.id.not_nil!, 2, tip, "github")
    noticed.save!
    Review.where(id: review.id.not_nil!).update_all(revision_count: 2)

    submitted = world.operations.submit(head: "work", review: 1, answers: [task.id], intent: "Line six reads Six.")

    submitted.revision.should eq 2
    Revision.where(review_id: review.id.not_nil!).count.should eq 2
    Revision.find!(noticed.id.not_nil!).author_name.should eq world.agent.name
    Review.find!(review.id.not_nil!).intent.should eq "Line six reads Six."
    AgentTask.find!(task.id).result_revision_id.should eq noticed.id

    # A revision someone asked for by name is not joined: one at a time.
    Revision.where(id: noticed.id.not_nil!).update_all(requested_ref: "work")
    expect_raises(Vintage::Agents::Refused, /already has a revision being read/) do
      world.operations.submit(head: "work", review: 1)
    end
  end

  it "answers a task only once, only its own, and only with a revision of the task's review" do
    world = world()
    review = opened(world)
    instruct(world, review)
    task = world.operations.work.task.not_nil!

    expect_raises(Vintage::Agents::Refused, /`answers` and `batch` need `review`/) do
      world.operations.submit("acme/platform", "work", "Another", answers: [task.id])
    end
    expect_raises(Vintage::Agents::Missing, "There is no task 999 for you") { world.operations.submit(head: "work", review: 1, answers: [999_i64]) }
    Revision.where(review_id: review.id.not_nil!).count.should eq 1

    other, _token = Fixtures.agent(world.organization, world.mchen, "second-bot")
    theirs = Vintage::Agents::Operations.new(other)
    expect_raises(Vintage::Agents::Missing) { theirs.progress(task.id, "Mine now") }
    expect_raises(Vintage::Agents::Refused, /You can change only the reviews you opened/) { theirs.submit(head: "work", review: 1) }
    expect_raises(Vintage::Agents::Refused, /only in threads of reviews you opened/) { theirs.reply(task.thread.not_nil!, "Hello") }
    theirs.work.task.should be_nil
    # It may read the review: it was given the repository.
    theirs.feedback(1).number.should eq 1

    world.operations.progress(task.id, "The tests do not pass", failed: true).message.should contain "could not do task"
    failed = AgentTask.find!(task.id)
    failed.state.should eq AgentTask::FAILED
    failed.failure.should eq "The tests do not pass"
    expect_raises(Vintage::Agents::Refused, /takes no more updates/) { world.operations.progress(task.id, "Still here") }
    expect_raises(Vintage::Agents::Refused, /already failed/) { world.operations.submit(head: "work", review: 1, answers: [task.id]) }
  end

  it "answers a question in the thread and marks the instruction as answered" do
    world = world()
    review = opened(world)
    thread = instruct(world, review, "Why six?")
    task = world.operations.work.task.not_nil!

    world.operations.reply(thread.id.not_nil!, "Because line five was taken.", finish_task: true).message.should contain "marked as answered"
    AgentTask.find!(task.id).state.should eq AgentTask::DONE
    comments = Comment.where(thread_id: thread.id.not_nil!).order(id: :asc).all
    comments.last.body.should eq "Because line five was taken."
    comments.last.by_agent?.should be_true
    expect_raises(Vintage::Agents::Refused) { world.operations.reply(thread.id.not_nil!, "  ") }
    expect_raises(Vintage::Agents::Missing) { world.operations.reply(4242_i64, "Hello") }
  end

  it "wakes a waiting agent when an instruction arrives, and returns empty-handed when none does" do
    world = world()
    review = opened(world)

    started = Time.instant
    world.operations.work(300.milliseconds).task.should be_nil
    (Time.instant - started).should be >= 250.milliseconds

    spawn do
      sleep 150.milliseconds
      instruct(world, review)
    end
    started = Time.instant
    task = world.operations.work(20.seconds).task
    task.try(&.instruction).should eq "Spell it Six, with a capital"
    (Time.instant - started).should be < 3.seconds
  end

  it "lets a review land only when landing is on and the policy is satisfied" do
    world = world()
    review = opened(world)
    expect_raises(Vintage::Agents::Refused, /Landing through Vintage is off for acme\/platform/) { world.operations.land(1) }

    Repository.where(id: world.repository.id.not_nil!).update_all(landing_enabled: true)
    expect_raises(Vintage::Agents::Refused, /V-1 cannot land yet\. Needs 1 approval/) { world.operations.land(1) }
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil

    revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
    Vintage::Reviews::Approve.give(review, revision, world.jonas)
    world.operations.land(1).message.should eq "V-1 is next to land."
    asked = Review.find!(review.id.not_nil!)
    asked.land_requested_at.should_not be_nil
    asked.land_requested_by.should eq "refactor-bot"
    landing = world.operations.feedback(1).landing
    landing.state.should eq "landed"
    landing.detail.should match(/\ALanded on main as [0-9a-f]{7}\.\z/)
    landing.requested_by.should eq "refactor-bot"
    Review.find!(review.id.not_nil!).status.should eq Review::LANDED
    expect_raises(Vintage::Agents::Refused, /V-1 has already landed/) { world.operations.land(1) }

    other, _token = Fixtures.agent(world.organization, world.mchen, "second-bot")
    expect_raises(Vintage::Agents::Refused, /You can change only the reviews you opened/) { Vintage::Agents::Operations.new(other).land(1) }
    expect_raises(Vintage::Agents::Missing) { world.operations.land(77) }
  end

  it "shows an agent nothing of another organization" do
    world = world()
    review = opened(world)
    thread = instruct(world, review)

    ana = Fixtures.user("ana")
    globex = Fixtures.organization("globex", members: [ana], repositories: ["platform"])
    outsider, _token = Fixtures.agent(globex, ana, "refactor-bot")
    theirs = Vintage::Agents::Operations.new(outsider)

    theirs.repositories.repositories.map(&.name).should eq ["globex/platform"]
    expect_raises(Vintage::Agents::Missing, "There is no review V-1 for you") { theirs.feedback(1) }
    expect_raises(Vintage::Agents::Missing) { theirs.land(1) }

    expect_raises(Vintage::Agents::Missing) { theirs.reply(thread.id.not_nil!, "Hello") }
    expect_raises(Vintage::Agents::Missing) { theirs.submit("acme/platform", "work", "Mine") }
    expect_raises(Vintage::Agents::Missing) { theirs.submit(head: "work", review: 1) }
    expect_raises(Vintage::Agents::Missing) { theirs.progress(AgentTask.first!.id.not_nil!, "Mine") }
    theirs.work.task.should be_nil
    Comment.where(thread_id: thread.id.not_nil!).count.should eq 1
    Review.count.should eq 1

    # Each organization counts its own reviews: with a V-1 in both, each agent reads its own.
    Fixtures.seeded(Fixtures.repository(globex, "platform")).commit("theirs", "Change", {"src/app.rb" => "theirs\n"}, from: "main")
    theirs.submit("globex/platform", "theirs", "Their change").review.should eq "V-1"
    theirs.feedback(1).title.should eq "Their change"
    theirs.feedback(1).threads.should be_empty
    world.operations.feedback(1).title.should eq "Rename line six"
    expect_raises(Vintage::Agents::Missing) { theirs.feedback(2) }
    Revision.where(review_id: review.id.not_nil!).count.should eq 1
  end

  it "does not count the approval of the agent's supervisor for a team, unless the rule says it counts" do
    world = world()
    team = Team.new(world.organization.id.not_nil!, Fixtures.github_id, "owners", "owners")
    team.save!
    [world.mchen, world.jonas].each { |user| TeamMember.new(team.id.not_nil!, user.github_id.not_nil!, user.login.not_nil!).save! }
    rule = "rules:\n  - name: app\n    when: {paths: [\"src/**\"]}\n    require: {team: owners, approvals: 1%s}\n"
    Organization.where(id: world.organization.id.not_nil!).update_all(policy: rule % "")
    review = opened(world)
    revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
    organization = Organization.find!(world.organization.id.not_nil!)

    Vintage::Reviews::Approve.give(review, revision, world.mchen)
    Vintage::Reviews::Standing.of(organization, revision).not_nil!.satisfied?.should be_false
    page = Web.get(Web.signed_in_as(world.jonas), "/acme/reviews/1")
    page.body.should contain "@mchen supervises refactor-bot, so that approval does not count for a team."

    Vintage::Reviews::Approve.give(review, revision, world.jonas)
    Vintage::Reviews::Standing.of(organization, revision).not_nil!.satisfied?.should be_true

    Approval.where(github_user_id: world.jonas.github_id.not_nil!).delete_all
    Organization.where(id: world.organization.id.not_nil!).update_all(policy: rule % ", supervisor_counts: true")
    counted = Organization.find!(world.organization.id.not_nil!)
    Vintage::Reviews::Standing.of(counted, Revision.find!(revision.id.not_nil!)).not_nil!.satisfied?.should be_true
  end

  it "proves a submitted fix, says so, and shows the proof in the feedback" do
    world = world()
    expect = Vintage::Hosts::Local::EXPECT_FILE
    world.workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
    world.workshop.commit("fix", "Fix", {"src/greet.rb" => "puts \"hello\"\n", expect => "expect src/greet.rb contains hello\n"}, from: "main")
    proof = Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [expect]))

    submitted = world.operations.submit("acme/platform", "fix", "Fix the greeting", proof: proof)
    submitted.message.should contain "will prove the fix with #{expect}"
    info = world.operations.feedback(submitted.number).proof.not_nil!
    info.kind.should eq "fix"
    info.tests.should eq [expect]
    info.state.should eq Proof::PROVED

    # A later revision keeps the declaration unless the call says otherwise; `null` removes it.
    world.workshop.commit("fix", "Again", {"src/greet.rb" => "puts \"hello!\"\n"})
    world.operations.submit("acme/platform", "fix", "Fix the greeting", review: submitted.number).message.should contain "will prove the fix"

    # A revision that says how it proves itself now is proved that way, even though reading it starts the proof.
    world.workshop.commit("fix", "Tidy", {"src/greet.rb" => "puts(\"hello!\")\n"})
    switched = world.operations.submit("acme/platform", "fix", "Fix the greeting", review: submitted.number,
      proof: Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("refactor", [] of String)))
    switched.message.should contain "will prove the refactor"
    latest = Revision.where(review_id: Review.find_by!(number: submitted.number).id.not_nil!).order(number: :desc).first!
    Vintage::Proofs.of(latest).not_nil!.kind.should eq Proof::REFACTOR
    removed = world.operations.submit("acme/platform", "fix", "Fix the greeting", review: submitted.number,
      proof: Vintage::Proofs::Change.new(true, nil))
    removed.message.should_not contain "prove"
    world.operations.feedback(submitted.number).proof.should be_nil
  end

  it "stores how a new review proves itself before its diff is read" do
    world = world()
    expect = Vintage::Hosts::Local::EXPECT_FILE
    world.workshop.commit("fix", "Fix", {expect => "expect src/app.rb contains line\n"}, from: "main")
    Vintage::Hosts.current = watcher = ProofWatcher.new(Vintage::Hosts.current)

    world.operations.submit("acme/platform", "fix", "Fix the greeting",
      proof: Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [expect])))

    # A worker reads the diff while the call is still being answered. A review it finds without a proof gets none.
    watcher.seen.first.should eq Proof::FIX
  end

  it "gives the agent a repair task when its proof fails" do
    world = world()
    expect = Vintage::Hosts::Local::EXPECT_FILE
    world.workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"hello\"\n"})
    world.workshop.commit("fix", "Test", {expect => "expect src/greet.rb contains hello\n"}, from: "main")

    submitted = world.operations.submit("acme/platform", "fix", "Fix the greeting",
      proof: Vintage::Proofs::Change.new(true, Vintage::Proofs.declaration("fix", [expect])))
    world.operations.feedback(submitted.number).proof.not_nil!.state.should eq Proof::UNPROVED
    task = AgentTask.where(agent_id: world.agent.id.not_nil!).first!
    task.kind.should eq AgentTask::PROOF
    task.instruction.should contain "do not show what it fixes"

    # A failed proof is counted apart from a landing that failed: it neither uses up nor blocks those tries.
    review = Review.find_by!(number: submitted.number)
    Vintage::Agents::Tasks.repair(review, AgentTask::PROOF, "again").should be_nil
    Vintage::Agents::Tasks.repair(review, AgentTask::CHECKS, "CI failed on main").not_nil!.round.should eq 1
  end
end
