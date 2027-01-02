require "../../spec_helper"

private record Yard, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop do
  def git(args : Array(String)) : String
    Vintage::Git::Command.run(args, dir: workshop.path).strip
  end

  def main : String
    workshop.tip("main").not_nil!
  end

  def subjects : Array(String)
    git(["log", "--format=%s", "main"]).lines
  end

  def branches : Array(String)
    git(["for-each-ref", "--format=%(refname:short)", "refs/heads"]).lines
  end
end

APP = (1..12).map { |n| "line #{n}" }

private def app(line : Int32, text : String) : String
  APP.map_with_index { |old, index| index + 1 == line ? text : old }.join("\n") + "\n"
end

# `ci: false` leaves checks to the example; otherwise the local host passes every commit at once.
private def yard(ci : Bool = true, landing : Bool = true) : Yard
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: ci)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = landing
  repository.save!
  Yard.new(organization, ana, ben, repository, Fixtures.seeded(repository))
end

private def change(yard : Yard, branch : String, files : Hash(String, String?), title : String) : Review
  yard.workshop.commit(branch, title, files, from: "main")
  Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), title, branch).review
end

private def approve(yard : Yard, review : Review) : Nil
  revision = Vintage::Landing::Queue.target(review).not_nil!
  Vintage::Reviews::Approve.give(review, revision, yard.ben)
end

private def request(yard : Yard, review : Review) : String
  Vintage::Landing::Queue.request(yard.organization, Review.find!(review.id.not_nil!), yard.repository, "ben")
end

private def approved(yard : Yard, branch : String, files : Hash(String, String?), title : String) : Review
  review = change(yard, branch, files, title)
  approve(yard, review)
  review
end

private def entry(review : Review) : LandingEntry
  LandingEntry.where(review_id: review.id.not_nil!).order(id: :desc).first!
end

private def status(review : Review) : String
  Review.find!(review.id.not_nil!).status
end

private def check(yard : Yard, sha : String, state : String, name : String = "ci") : Nil
  Vintage::Landing::Checks.record(yard.repository, sha, name, state)
  Vintage::Background.land(yard.repository.id.not_nil!)
end

private def feed(yard : Yard) : String
  Vintage::Landing::Feed.recent(yard.repository).map(&.line).join("\n")
end

# Has the local host treat every push of a landing branch (or of `refs`) as `script` says (`$new` is the pushed commit).
# Real Git answers, so the examples see what a refusing or a failing host really prints.
private def on_landing_push(yard : Yard, script : String, refs : String = "refs/heads/vintage/landing/*") : Nil
  hook = File.join(yard.workshop.path, "hooks", "pre-receive")
  FileUtils.mkdir_p(File.dirname(hook))
  File.write(hook, <<-SH)
    #!/bin/sh
    while read old new ref; do
      case "$new" in *[!0]*) ;; *) continue ;; esac
      case "$ref" in #{refs}) ;; *) continue ;; esac
      #{script}
    done
    SH
  File.chmod(hook, 0o755)
end

# As GitHub does for an app without the Workflows permission.
REFUSE_WORKFLOWS = %(if git diff --name-only main "$new" | grep -q "^.github/workflows/"; then echo "no workflows from you" >&2; exit 1; fi)
# The connection is lost in the middle of a push.
HANG_UP = "kill -9 $PPID"

# Asks for each to land before the queue is looked at, then has the worker look once.
private def queue(yard : Yard, *reviews : Review) : Nil
  Vintage::Background.inline = false
  reviews.each { |review| request(yard, review) }
  Vintage::Background.inline = true
  Vintage::Landing::Orchestrator.sweep
end

private def testing_batches : Array(Int64)
  LandingBatch.where(state: LandingBatch::TESTING).all.map(&.id.not_nil!)
end

describe Vintage::Landing::Orchestrator do
  it "lands an approved review as one commit on the default branch" do
    yard = yard()
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")

    request(yard, review).should eq "V-1 is next to land."

    status(review).should eq Review::LANDED
    landed = entry(review)
    landed.state.should eq LandingEntry::LANDED
    landed.landed_sha.should eq yard.main
    yard.git(["rev-parse", "main^"]).should eq before
    yard.git(["show", "main:src/app.rb"]).should contain "line six"
    message = yard.git(["log", "-1", "--format=%an|%cn|%B", "main"])
    message.should start_with "ana|Vintage|Spell out six (V-1)"
    message.should contain "Approved-by: @ben"
    message.should contain "/acme/reviews/1"
    yard.branches.should_not contain "vintage/landing/1"
    feed(yard).should contain "V-1 landed on main as #{yard.main[0, 7]}."
    Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository).sentence.should eq "Landed on main as #{yard.main[0, 7]}."
  end

  it "stands still while the operator holds landing, and goes on afterwards" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")

    Azu::Features.with(:landing, false) do
      request(yard, review).should eq "V-1 is queued to land. #{Vintage::Landing::Hold::SENTENCE}"
      entry(review).state.should eq LandingEntry::QUEUED
      Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository).sentence.should eq Vintage::Landing::Hold::SENTENCE
    end

    Vintage::Landing::Orchestrator.sweep.should eq 1
    tip = entry(review).merge_sha.not_nil!

    Azu::Features.with(:landing, false) do
      check(yard, tip, Check::PASSED)
      yard.main.should eq before
      entry(review).state.should eq LandingEntry::TESTING
    end

    Vintage::Landing::Orchestrator.sweep
    yard.main.should eq tip
    status(review).should eq Review::LANDED
  end

  it "does not count the time on hold against the checks" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    LandingBatch.where(state: LandingBatch::TESTING).update_all(created_at: Time.utc - 2.hours)

    Azu::Features.with(:landing, false) { Vintage::Landing::Orchestrator.sweep }
    Vintage::Landing::Orchestrator.sweep
    entry(review).state.should eq LandingEntry::TESTING

    LandingBatch.where(state: LandingBatch::TESTING).update_all(waits_from: Time.utc - 2.hours)
    Vintage::Landing::Orchestrator.sweep
    entry(review).state.should eq LandingEntry::FAILED
  end

  it "ends a batch whose changes were all taken out while landing was on hold" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    Azu::Features.with(:landing, false) do
      LandingEntry.where(review_id: review.id.not_nil!).update_all(state: LandingEntry::CANCELLED)
      Vintage::Landing::Orchestrator.sweep
      LandingBatch.where(state: LandingBatch::TESTING).count.should eq 1
    end

    Vintage::Landing::Orchestrator.sweep
    LandingBatch.where(state: LandingBatch::TESTING).count.should eq 0
  end

  it "is held by a switch in the database, which every process reads at once" do
    Azu::CONFIG.features.store.should be_a Vintage::FlagStore
    Azu::Features.disable(:landing)
    Vintage::Landing::Hold.on?.should be_true
    Setting.find_by(key: "flag:landing").not_nil!.sealed.should be_false
    Azu::Features.reset(:landing)
    Vintage::Landing::Hold.on?.should be_false
  end

  it "keeps a request made early and lands the review when its approval arrives" do
    yard = yard()
    before = yard.main
    review = change(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")

    request(yard, review).should eq "V-1 lands as soon as it has its approvals."
    LandingEntry.where(review_id: review.id.not_nil!).count.should eq 0
    yard.main.should eq before
    Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository).state.should eq "requested"

    approve(yard, Review.find!(review.id.not_nil!))
    status(review).should eq Review::LANDED
  end

  it "does nothing for a review nobody asked to land" do
    yard = yard()
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    Vintage::Background.land(yard.repository.id.not_nil!)
    yard.main.should eq before
    status(review).should eq Review::OPEN
  end

  it "tests the commit that would land, and moves the branch only when its checks pass" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)

    testing = entry(review)
    testing.state.should eq LandingEntry::TESTING
    tip = testing.merge_sha.not_nil!
    yard.main.should eq before
    yard.workshop.tip("vintage/landing/1").should eq tip
    standing = Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository)
    standing.sentence.should eq "Being tested on top of main as #{tip[0, 7]}. It lands when its checks pass."

    check(yard, tip, Check::PENDING)
    yard.main.should eq before
    check(yard, tip, Check::PASSED)
    yard.main.should eq tip
    status(review).should eq Review::LANDED
    yard.workshop.tip("vintage/landing/1").should be_nil
  end

  it "sends a review whose checks fail back, and leaves the branch alone" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    check(yard, entry(review).merge_sha.not_nil!, Check::FAILED, "unit")

    yard.main.should eq before
    status(review).should eq Review::OPEN
    failed = entry(review)
    failed.state.should eq LandingEntry::FAILED
    failed.failure.not_nil!.should start_with "The check unit failed on"
    yard.workshop.tip("vintage/landing/1").should be_nil
    Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository).state.should eq "failed"

    # It is not tried again by itself, only when someone asks again.
    Vintage::Landing::Queue.consider(Review.find!(review.id.not_nil!))
    LandingEntry.where(review_id: review.id.not_nil!).count.should eq 1
    request(yard, review)
    entry(review).state.should eq LandingEntry::TESTING
  end

  it "waits for the checks a repository names" do
    yard = yard(ci: false)
    yard.repository.required_checks = "unit\nlint"
    yard.repository.save!
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    tip = entry(review).merge_sha.not_nil!

    check(yard, tip, Check::PASSED, "unit")
    check(yard, tip, Check::FAILED, "optional-docs")
    status(review).should eq Review::OPEN
    check(yard, tip, Check::PASSED, "lint")
    status(review).should eq Review::LANDED
  end

  it "lands without waiting when the repository has no checks" do
    yard = yard(ci: false)
    yard.repository.ci_mode = Repository::NONE
    yard.repository.save!
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    status(review).should eq Review::LANDED
    yard.branches.should eq ["main", "six"]
  end

  it "takes a failed batch apart and tests each change alone" do
    yard = yard(ci: false)
    code = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    docs = approved(yard, "docs", {"README.md" => "# App\n\nA small, fast service.\n"}, "Say it is fast")
    # Both are asked for before the queue is looked at, so they form one batch.
    Vintage::Background.inline = false
    [code, docs].each do |review|
      Review.where(id: review.id.not_nil!).update_all(land_requested_at: Time.utc, land_requested_by: "ben")
      LandingEntry.new(review.organization_id, review.repository_id, review.id.not_nil!, Vintage::Landing::Queue.target(review).not_nil!.id.not_nil!, "ben").save!
    end
    Vintage::Background.inline = true
    before = yard.main
    Vintage::Background.land(yard.repository.id.not_nil!)

    batch = LandingBatch.find!(1_i64)
    [entry(code), entry(docs)].map(&.batch_id).should eq [1_i64, 1_i64]
    yard.git(["rev-list", "--count", "#{before}..#{batch.tip_sha}"]).should eq "2"
    feed(yard).should contain "Testing V-1 and V-2 together"

    check(yard, batch.tip_sha, Check::FAILED)
    LandingBatch.find!(1_i64).state.should eq LandingBatch::FAILED
    feed(yard).should contain "V-1 and V-2 failed together."
    first = entry(code)
    first.state.should eq LandingEntry::TESTING
    first.solo.should be_true
    entry(docs).state.should eq LandingEntry::QUEUED

    check(yard, first.merge_sha.not_nil!, Check::PASSED)
    status(code).should eq Review::LANDED
    second = entry(docs)
    second.state.should eq LandingEntry::TESTING
    check(yard, second.merge_sha.not_nil!, Check::FAILED)
    status(docs).should eq Review::OPEN
    entry(docs).state.should eq LandingEntry::FAILED
    yard.subjects.first.should eq "Spell out six (V-1)"
  end

  it "lands a whole batch when its checks pass" do
    yard = yard(ci: false)
    code = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    docs = approved(yard, "docs", {"README.md" => "# App\n\nA small, fast service.\n"}, "Say it is fast")
    Vintage::Background.inline = false
    [code, docs].each { |review| request(yard, review) }
    Vintage::Background.inline = true
    Vintage::Background.land(yard.repository.id.not_nil!)
    check(yard, LandingBatch.find!(1_i64).tip_sha, Check::PASSED)

    [status(code), status(docs)].should eq [Review::LANDED, Review::LANDED]
    yard.subjects.first(2).should eq ["Say it is fast (V-2)", "Spell out six (V-1)"]
    entry(docs).landed_sha.should eq yard.main
    entry(code).landed_sha.should eq yard.git(["rev-parse", "main^"])
  end

  it "does not put two changes to the same file in one batch" do
    yard = yard(ci: false)
    six = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    nine = approved(yard, "nine", {"src/app.rb" => app(9, "line nine")}, "Spell out nine")
    Vintage::Background.inline = false
    [six, nine].each { |review| request(yard, review) }
    Vintage::Background.inline = true
    Vintage::Background.land(yard.repository.id.not_nil!)

    entry(six).state.should eq LandingEntry::TESTING
    entry(nine).state.should eq LandingEntry::QUEUED
    check(yard, entry(six).merge_sha.not_nil!, Check::PASSED)
    # The second is merged on top of the first and tested as that.
    entry(nine).state.should eq LandingEntry::TESTING
    check(yard, entry(nine).merge_sha.not_nil!, Check::PASSED)
    yard.git(["show", "main:src/app.rb"]).should contain "line six\n"
    yard.git(["show", "main:src/app.rb"]).should contain "line nine\n"
  end

  it "stops a review that no longer merges and says which files conflict" do
    yard = yard()
    first = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    second = approved(yard, "seis", {"src/app.rb" => app(6, "line seis")}, "Six in Spanish")
    request(yard, first)
    landed = yard.main
    request(yard, second)

    yard.main.should eq landed
    status(second).should eq Review::OPEN
    stopped = entry(second)
    stopped.state.should eq LandingEntry::CONFLICT
    stopped.failure.should eq "It no longer merges into main: src/app.rb conflicts."
    AgentTask.count.should eq 0
  end

  it "hands a conflict to the agent that wrote the review, and lands its answer once that is approved" do
    yard = yard()
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    operations = Vintage::Agents::Operations.new(agent)
    yard.workshop.commit("seis", "Six in Spanish", {"src/app.rb" => app(6, "line seis")}, from: "main")
    operations.submit("acme/platform", "seis", "Six in Spanish")
    review = Review.find_by!(number: 1)
    approve(yard, review)
    other = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, other)

    operations.land(1).message.should eq "V-1 is next to land."
    operations.feedback(1).landing.state.should eq "conflict"
    task = AgentTask.find_by!(review_id: review.id.not_nil!)
    task.kind.should eq AgentTask::CONFLICT
    task.instruction.should contain "V-1 no longer merges into main: src/app.rb."
    task.thread_id.should be_nil
    work = operations.work.task.not_nil!
    work.kind.should eq "conflict"

    # The agent resolves it on top of main and answers with a new revision, which needs approving again.
    yard.workshop.delete_branch("seis")
    yard.workshop.commit("seis", "Six in Spanish, on main", {"src/app.rb" => app(6, "line seis")}, from: "main")
    operations.submit(review: 1, head: "seis", answers: [task.id.not_nil!])
    AgentTask.find!(task.id.not_nil!).state.should eq AgentTask::DONE
    status(review).should eq Review::OPEN
    operations.feedback(1).landing.state.should eq "requested"
    approve(yard, Review.find!(review.id.not_nil!))
    status(review).should eq Review::LANDED
    yard.git(["show", "main:src/app.rb"]).should contain "line seis"
  end

  it "takes back what the agent was still asked when its review lands" do
    yard = yard()
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    operations = Vintage::Agents::Operations.new(agent)
    yard.workshop.commit("six", "Six in words", {"src/app.rb" => app(6, "line six")}, from: "main")
    operations.submit("acme/platform", "six", "Six in words")
    review = Review.find_by!(number: 1)
    revision = Vintage::Landing::Queue.target(review).not_nil!
    thread = Vintage::Threads::Open.new.call(review, revision, Fixtures.author(yard.ana), "Why not seven?", instruct: true)
    approve(yard, review)
    request(yard, review)

    status(review).should eq Review::LANDED
    task = AgentTask.find_by!(thread_id: thread.id.not_nil!)
    task.state.should eq AgentTask::FAILED
    task.failure.should eq "Withdrawn by @ben."
    operations.work.task.should be_nil
  end

  it "asks an agent to repair a review three times at most, one repair at a time, and never a person" do
    yard = yard(ci: false)
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    operations = Vintage::Agents::Operations.new(agent)
    yard.workshop.commit("six", "Spell out six", {"src/app.rb" => app(6, "line six")}, from: "main")
    operations.submit("acme/platform", "six", "Spell out six")
    review = Review.find_by!(number: 1)
    approve(yard, review)

    3.times do |round|
      request(yard, review)
      check(yard, entry(review).merge_sha.not_nil!, Check::FAILED, "unit-#{round}")
      entry(review).state.should eq LandingEntry::FAILED
      tasks = AgentTask.where(review_id: review.id.not_nil!).order(id: :asc).all
      tasks.size.should eq round + 1
      tasks.last.kind.should eq AgentTask::CHECKS
      tasks.last.round.should eq round + 1
      tasks.last.instruction.should contain "The check unit-#{round} failed"
      # A second failure while the repair is still open asks for nothing more.
      Vintage::Agents::Tasks.repair(Review.find!(review.id.not_nil!), AgentTask::CHECKS, "again").should be_nil
      AgentTask.where(id: tasks.last.id.not_nil!).update_all(state: AgentTask::DONE)
    end

    request(yard, review)
    check(yard, entry(review).merge_sha.not_nil!, Check::FAILED, "unit-3")
    entry(review).state.should eq LandingEntry::FAILED
    AgentTask.where(review_id: review.id.not_nil!).count.should eq 3
    feed(yard).scan("was asked to repair V-1").size.should eq 3

    # A person's review that fails asks nobody.
    theirs = approved(yard, "seven", {"README.md" => "# App\n\nSeven.\n"}, "Seven")
    request(yard, theirs)
    check(yard, entry(theirs).merge_sha.not_nil!, Check::FAILED, "unit")
    entry(theirs).state.should eq LandingEntry::FAILED
    AgentTask.where(review_id: theirs.id.not_nil!).count.should eq 0
  end

  it "tells a queued review its place among those waiting, not counting what is under test" do
    yard = yard(ci: false)
    reviews = %w[six seis sechs].map do |word|
      approved(yard, word, {"src/app.rb" => app(6, "line #{word}")}, "Six as #{word}")
    end
    reviews.each { |review| request(yard, review) }
    sentences = reviews.map { |review| Vintage::Landing::Standing.of(Review.find!(review.id.not_nil!), yard.repository).sentence }

    sentences[0].should start_with "Being tested on top of main as "
    sentences[1].should eq "Next in line, after what is under test on main."
    sentences[2].should eq "Queued to land, number 2 in line."
  end

  it "tests a batch again when the default branch moved under it" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    old = entry(review).merge_sha.not_nil!
    pushed = yard.workshop.commit("main", "Hotfix pushed directly", {"NOTES.md" => "hot\n"})

    check(yard, old, Check::PASSED)
    yard.main.should eq pushed
    again = entry(review)
    again.state.should eq LandingEntry::TESTING
    again.merge_sha.should_not eq old
    LandingBatch.find!(1_i64).state.should eq LandingBatch::STALE
    feed(yard).should contain "V-1 is tested again: main moved."

    check(yard, again.merge_sha.not_nil!, Check::PASSED)
    status(review).should eq Review::LANDED
    yard.git(["rev-parse", "main^"]).should eq pushed
    yard.git(["show", "main:NOTES.md"]).should eq "hot"
  end

  it "does not land a revision nobody approved: a new revision leaves the queue" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    tip = entry(review).merge_sha.not_nil!

    yard.workshop.commit("six", "And a back door", {"src/backdoor.rb" => "open\n"})
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(yard.ana), "six")
    check(yard, tip, Check::PASSED)

    yard.main.should eq before
    status(review).should eq Review::OPEN
    entry(review).state.should eq LandingEntry::CANCELLED
    entry(review).failure.should eq "A newer revision arrived; it needs its own approvals."

    approve(yard, Review.find!(review.id.not_nil!))
    entry(review).state.should eq LandingEntry::TESTING
  end

  it "does not land a review whose approval was taken back while it was tested" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    tip = entry(review).merge_sha.not_nil!
    Vintage::Reviews::Approve.withdraw(Review.find!(review.id.not_nil!), Vintage::Landing::Queue.target(review).not_nil!, yard.ben)

    check(yard, tip, Check::PASSED)
    yard.main.should eq before
    status(review).should eq Review::OPEN
    entry(review).state.should eq LandingEntry::CANCELLED
  end

  it "takes a review out of the queue when asked" do
    yard = yard(ci: false)
    before = yard.main
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    tip = entry(review).merge_sha.not_nil!
    Vintage::Landing::Queue.cancel(Review.find!(review.id.not_nil!), yard.repository, "ben")

    check(yard, tip, Check::PASSED)
    yard.main.should eq before
    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    entry(review).state.should eq LandingEntry::CANCELLED
    feed(yard).should contain "V-1 was taken out of the queue by ben."
    yard.workshop.tip("vintage/landing/1").should be_nil
  end

  # Found by the landing simulation (sim/landing_sim.cr, seed 0x1): the first change of a batch was taken out
  # while the batch was under test, and when the batch passed, its tip landed with that change still in it.
  it "tests a batch again without a change taken out of it while under test" do
    yard = yard(ci: false)
    code = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    docs = approved(yard, "docs", {"README.md" => "# App\n\nA small, fast service.\n"}, "Say it is fast")
    Vintage::Background.inline = false
    [code, docs].each do |review|
      Review.where(id: review.id.not_nil!).update_all(land_requested_at: Time.utc, land_requested_by: "ben")
      LandingEntry.new(review.organization_id, review.repository_id, review.id.not_nil!, Vintage::Landing::Queue.target(review).not_nil!.id.not_nil!, "ben").save!
    end
    Vintage::Background.inline = true
    before = yard.main
    Vintage::Background.land(yard.repository.id.not_nil!)
    tested = LandingBatch.find!(1_i64).tip_sha

    Vintage::Landing::Queue.cancel(Review.find!(code.id.not_nil!), yard.repository, "ana")
    check(yard, tested, Check::PASSED)

    yard.main.should eq before
    LandingBatch.find!(1_i64).state.should eq LandingBatch::STALE
    entry(code).state.should eq LandingEntry::CANCELLED
    alone = entry(docs)
    alone.state.should eq LandingEntry::TESTING
    alone.batch_id.should eq 2_i64

    check(yard, alone.merge_sha.not_nil!, Check::PASSED)
    status(docs).should eq Review::LANDED
    status(code).should eq Review::OPEN
    yard.git(["show", "main:src/app.rb"]).should_not contain "line six"
  end

  # Seen on the first live run: a request made before the approval was taken back, and the activity said the
  # review had left a queue it was never in.
  it "says a request was taken back, not that the review left the queue, when it was never in line" do
    yard = yard()
    review = change(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review).should eq "V-1 lands as soon as it has its approvals."

    Vintage::Landing::Queue.cancel(Review.find!(review.id.not_nil!), yard.repository, "ben")

    Review.find!(review.id.not_nil!).land_requested_at.should be_nil
    feed(yard).should contain "ben took back the request to land V-1."
    feed(yard).should_not contain "queue"
  end

  it "gives up on checks that never report" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    LandingBatch.where(id: 1_i64).update_all(created_at: Time.utc - 2.hours)
    Vintage::Landing::Orchestrator.sweep

    failed = entry(review)
    failed.state.should eq LandingEntry::FAILED
    failed.failure.not_nil!.should contain "No check reported"
    failed.failure.not_nil!.should contain "vintage/landing/*"
  end

  # Found by the landing simulation (sim/landing_sim.cr, with faults): a lost connection after a batch was closed
  # left its change under test in no batch, and the queue stood still from then on.
  it "picks up a change left under test by a step that stopped after closing its batch" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    # The step stopped between closing the batch and taking its entry out.
    LandingBatch.where(id: 1_i64).update_all(state: LandingBatch::FAILED, failure: "No check reported.")
    Vintage::Landing::Orchestrator.sweep

    again = entry(review)
    again.state.should eq LandingEntry::TESTING
    again.batch_id.should eq 2
    check(yard, again.merge_sha.not_nil!, Check::PASSED)
    status(review).should eq Review::LANDED

    # The same after a landing: the branch moved, the rows that say so were not written.
    docs = approved(yard, "docs", {"README.md" => "# App\n"}, "Shorter")
    request(yard, docs)
    tip = entry(docs).merge_sha.not_nil!
    yard.git(["update-ref", "refs/heads/main", tip])
    LandingBatch.where(id: entry(docs).batch_id.not_nil!).update_all(state: LandingBatch::LANDED)
    Vintage::Landing::Orchestrator.sweep

    entry(docs).state.should eq LandingEntry::LANDED
    entry(docs).landed_sha.should eq tip
    status(docs).should eq Review::LANDED
  end

  # Found by the landing simulation (sim/landing_sim.cr, with faults): the push to main went through and the step
  # stopped before closing the batch; the next step saw main moved, called the batch stale and queued the change again.
  it "records a landing whose push went through when the step stopped right after it" do
    yard = yard(ci: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    request(yard, review)
    tip = entry(review).merge_sha.not_nil!
    batch = entry(review).batch_id.not_nil!
    yard.git(["update-ref", "refs/heads/main", tip])
    Vintage::Landing::Orchestrator.sweep

    LandingBatch.find!(batch).state.should eq LandingBatch::LANDED
    entry(review).state.should eq LandingEntry::LANDED
    entry(review).landed_sha.should eq tip
    status(review).should eq Review::LANDED
    yard.main.should eq tip
  end

  # Found by the landing simulation (sim/landing_sim.cr, with faults): an unlock that failed left the lock with a
  # pooled connection, and every later step on another connection was refused.
  it "does not keep later steps out when its lock cannot be given back" do
    key = Vintage::Landing::Orchestrator::LOCK + 999
    VintageDB.exec_query do |connection|
      connection.query_one("SELECT pg_try_advisory_lock($1)", key, as: Bool).should be_true
      # An aborted transaction refuses the unlock, as a cancelled query or a timeout would.
      connection.exec("BEGIN")
      expect_raises(Exception) { connection.exec("SELECT 1 / 0") }
      Vintage::Landing::Orchestrator.unlock(connection, key)
    end

    DB.connect(ENV["DATABASE_URL"]) do |other|
      other.query_one("SELECT pg_try_advisory_lock($1)", key, as: Bool).should be_true
      other.exec("SELECT pg_advisory_unlock($1)", key)
    end
  end

  # Seen on 2026-12-21: GitHub refused the landing branch of a change that edits a workflow file, and every step
  # from then on failed on that same push, with everything behind it waiting.
  it "takes a change the Git host refuses out of the queue with its reason, and goes on with the next" do
    yard = yard(ci: false)
    before = yard.main
    on_landing_push(yard, REFUSE_WORKFLOWS)
    files = {".github/workflows/ci.yml" => "on: push\n", "src/app.rb" => app(6, "line six")} of String => String?
    workflow = approved(yard, "ci", files, "Run CI")
    # It touches a file of the first, so the two are never in one batch.
    behind = approved(yard, "nine", {"src/app.rb" => app(9, "line nine")}, "Spell out nine")
    queue(yard, workflow, behind)

    refused = entry(workflow)
    refused.state.should eq LandingEntry::FAILED
    reason = refused.failure.not_nil!
    reason.should start_with "The Git host refused the commit to test: pre-receive hook declined."
    standing = Vintage::Landing::Standing.of(Review.find!(workflow.id.not_nil!), yard.repository)
    standing.state.should eq "failed"
    standing.sentence.should eq reason
    feed(yard).should contain "V-1 did not land. #{reason}"
    LandingBatch.find!(1_i64).state.should eq LandingBatch::FAILED

    entry(behind).state.should eq LandingEntry::TESTING
    testing_batches.should eq [entry(behind).batch_id]
    yard.main.should eq before
    check(yard, entry(behind).merge_sha.not_nil!, Check::PASSED)
    status(behind).should eq Review::LANDED
    status(workflow).should eq Review::OPEN
    LandingEntry.where(review_id: workflow.id.not_nil!).count.should eq 1

    # Once the host takes it, asking again lands it.
    File.delete(File.join(yard.workshop.path, "hooks", "pre-receive"))
    request(yard, workflow)
    check(yard, entry(workflow).merge_sha.not_nil!, Check::PASSED)
    status(workflow).should eq Review::LANDED
  end

  it "finds the refused change of a batch by testing each alone, and asks no agent to repair it" do
    yard = yard(ci: false)
    on_landing_push(yard, REFUSE_WORKFLOWS)
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    docs = approved(yard, "docs", {"README.md" => "# App\n\nA small, fast service.\n"}, "Say it is fast")
    yard.workshop.commit("ci", "Run CI", {".github/workflows/ci.yml" => "on: push\n"}, from: "main")
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "ci", "Run CI")
    workflow = Review.find_by!(number: 2)
    approve(yard, workflow)
    code = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    queue(yard, docs, workflow, code)

    feed(yard).should contain "V-1, V-2 and V-3 failed together. The Git host refused"
    [docs, code].each do |review|
      entry(review).state.should_not eq LandingEntry::FAILED
      check(yard, entry(review).merge_sha.not_nil!, Check::PASSED)
      status(review).should eq Review::LANDED
    end
    entry(workflow).state.should eq LandingEntry::FAILED
    entry(workflow).failure.not_nil!.should start_with "The Git host refused the commit to test"
    AgentTask.count.should eq 0
  end

  it "blames no change for a push that did not get through: it keeps its place and is tried again" do
    yard = yard(ci: false)
    on_landing_push(yard, HANG_UP)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    behind = approved(yard, "nine", {"src/app.rb" => app(9, "line nine")}, "Spell out nine")
    # What Git said is in the log, not only that it could not.
    Log.capture do |logs|
      queue(yard, review, behind)
      logs.check(:warn, /could not be stepped \(Git could not do this: .*hung up/)
    end
    Vintage::Landing::Orchestrator.sweep

    [review, behind].each do |waiting|
      entry(waiting).state.should eq LandingEntry::QUEUED
      entry(waiting).failure.should be_nil
      entry(waiting).solo.should be_false
    end
    testing_batches.should be_empty
    feed(yard).should_not contain "did not land"

    Log.capture do |logs|
      expect_raises(Vintage::Git::Error) { Vintage::LandRepositoryJob.new(yard.repository.id.not_nil!).perform }
      logs.check(:warn, /could not be stepped \(Git could not do this: .*hung up/)
    end

    File.delete(File.join(yard.workshop.path, "hooks", "pre-receive"))
    Vintage::Landing::Orchestrator.sweep
    entry(review).state.should eq LandingEntry::TESTING
    check(yard, entry(review).merge_sha.not_nil!, Check::PASSED)
    status(review).should eq Review::LANDED
  end

  # Seen on 2027-01-02: GitHub would not let the app move the default branch of one repository, and what it said was lost.
  it "says why the Git host would not move the default branch, and lands the change once it does" do
    yard = yard(ci: false)
    before = yard.main
    on_landing_push(yard, %(echo "Changes must be made through a pull request. https://x-access-token:ghs_abc123@github.com/a/b" >&2; exit 1), "refs/heads/main")
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    yard.workshop.commit("six", "Spell out six", {"src/app.rb" => app(6, "line six")}, from: "main")
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "six", "Spell out six")
    review = Review.find_by!(number: 1)
    approve(yard, review)
    queue(yard, review)
    Log.capture do |logs|
      check(yard, entry(review).merge_sha.not_nil!, Check::PASSED)
      logged = logs.check(:warn, /refused to move main .*Changes must be made through a pull request/).entry.message
      logged.should_not contain "ghs_abc123"
    end

    reason = entry(review).failure.not_nil!
    reason.should start_with "main could not be moved: the Git host refused the push (pre-receive hook declined)."
    Vintage::Landing::Failure.kind(LandingEntry::FAILED, reason).should eq "push"
    feed(yard).should contain "V-1 did not land. #{reason}"
    yard.main.should eq before
    AgentTask.count.should eq 0

    File.delete(File.join(yard.workshop.path, "hooks", "pre-receive"))
    request(yard, review)
    check(yard, entry(review).merge_sha.not_nil!, Check::PASSED)
    status(review).should eq Review::LANDED
  end

  it "tries again to move the default branch when the push did not get through, without testing the change anew" do
    yard = yard(ci: false)
    on_landing_push(yard, HANG_UP, "refs/heads/main")
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    queue(yard, review)
    tested = entry(review).merge_sha.not_nil!
    Vintage::Landing::Checks.record(yard.repository, tested, "ci", Check::PASSED)
    Log.capture do |logs|
      Vintage::Landing::Orchestrator.sweep
      logs.check(:warn, /could not be stepped \(Git could not do this: .*hung up/)
    end
    entry(review).state.should eq LandingEntry::TESTING
    entry(review).failure.should be_nil
    feed(yard).should_not contain "did not land"

    File.delete(File.join(yard.workshop.path, "hooks", "pre-receive"))
    Vintage::Landing::Orchestrator.sweep
    status(review).should eq Review::LANDED
    yard.main.should eq tested
  end

  it "refuses what cannot land" do
    yard = yard(landing: false)
    review = approved(yard, "six", {"src/app.rb" => app(6, "line six")}, "Spell out six")
    Vintage::Landing::Queue.refusal(yard.organization, review, yard.repository).not_nil!.should start_with "Landing through Vintage is off for acme/platform."

    yard.repository.landing_enabled = true
    yard.repository.save!
    unapproved = change(yard, "docs", {"README.md" => "# App\n"}, "Shorter")
    Vintage::Landing::Queue.refusal(yard.organization, unapproved, yard.repository).not_nil!.should start_with "V-2 cannot land yet."
    Vintage::Landing::Queue.refusal(yard.organization, review, yard.repository).should be_nil
  end
end

describe Vintage::Landing::Checks do
  it "judges a commit by the checks that reported, or by the ones a repository names" do
    yard = yard(ci: false)
    sha = yard.main
    verdict = -> { Vintage::Landing::Checks.verdict(Repository.find!(yard.repository.id.not_nil!), sha) }
    verdict.call.none?.should be_true
    Vintage::Landing::Checks.record(yard.repository, sha, "unit", Check::PENDING)
    verdict.call.pending?.should be_true
    Vintage::Landing::Checks.record(yard.repository, sha, "unit", Check::PASSED)
    verdict.call.passed?.should be_true
    Check.count.should eq 1
    Vintage::Landing::Checks.record(yard.repository, sha, "lint", Check::FAILED, "2 offences")
    verdict.call.failed?.should be_true
    Vintage::Landing::Checks.failed(yard.repository, sha).should eq ["lint"]

    yard.repository.required_checks = "unit"
    yard.repository.save!
    verdict.call.passed?.should be_true
    yard.repository.required_checks = "unit\ndeploy"
    yard.repository.save!
    verdict.call.pending?.should be_true
  end
end
