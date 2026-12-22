require "../../spec_helper"
require "openssl/hmac"

private alias Files = Hash(String, String?)
private alias Given = Hash(String, {String, String})

private record Yard, organization : Organization, ana : User, ben : User, repository : Repository, workshop : Vintage::Hosts::Workshop,
  review : Review do
  def reading : Vintage::Conflicts::Reading
    Vintage::Conflicts::Reading.new(fresh, repository, Vintage::Repositories::Visibility.everything)
  end

  def fresh : Review
    Review.find!(review.id.not_nil!)
  end

  # Answers every conflict with `choice`, in order.
  def answer(user : User, *choices : {String, String}) : Vintage::Conflicts::Reading
    reading = reading()
    given = reading.regions.keys.zip(choices.to_a).to_h
    Vintage::Conflicts::Draft.save(fresh, user, reading, given)
    reading
  end

  def commit(user : User, reading : Vintage::Conflicts::Reading) : Nil
    Vintage::Conflicts::Commit.new(organization, repository, fresh, user, Vintage::Repositories::Visibility.everything)
      .run(reading.head, reading.target, true)
  end

  def resolve(user : User, *choices : {String, String}) : String
    commit(user, answer(user, *choices))
    workshop.tip("change").not_nil!
  end

  def git(*args) : String
    Vintage::Git::Command.run(args.to_a, dir: workshop.path)
  end

  def revisions : Array(Revision)
    Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
  end

  def refusal(user : User) : String?
    target = Vintage::Reviews::Standing.target(revisions)
    Vintage::Reviews::Approve.refusal(fresh, repository, target, user, true, Vintage::Repositories::Visibility.everything)
  end

  # What GitHub tells about the tip of the review's branch.
  def pushed : Nil
    body = {ref: "refs/heads/change", after: workshop.tip("change"), repository: {id: repository.github_id}, sender: {login: "vintage[bot]"}}.to_json
    signature = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "hook-secret", body)}"
    Vintage::Webhooks::Receive.call(body, signature, Random::Secure.hex(8), "push")
  end
end

# A commit about which GitHub tells Vintage before Vintage itself has made a revision of it.
private class Raced < Vintage::Conflicts::Commit
  property told : -> = -> { }

  private def revise : Nil
    told.call
    super
  end
end

private def numbered(changes = {} of Int32 => String, last : String = "\n") : String
  (1..30).map { |n| changes[n]? || "line #{n}" }.join("\n") + last
end

private def yard(before = Files{"a.txt" => numbered},
                 main = Files{"a.txt" => numbered({5 => "five", 12 => "main only", 20 => "twenty"}), "main.txt" => "main\n"},
                 change = Files{"a.txt" => numbered({5 => "cinq", 28 => "change only", 20 => "vingt"}), "change.txt" => "change\n"}) : Yard
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  Fixtures.app
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Start", before)
  workshop.commit("change", "The change", change, from: "main")
  workshop.commit("main", "Main moves", main)
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "The change", "change").review
  Yard.new(organization, ana, ben, repository, workshop, review)
end

describe Vintage::Conflicts::Commit do
  it "commits a merge of both branches in which only the conflicting lines were decided" do
    yard = yard()
    head, target = yard.workshop.tip("change"), yard.workshop.tip("main")
    commit = yard.resolve(yard.ben, {"main", ""}, {"edit", "vingt\r\ntwenty\r\ntrente"})

    yard.git("rev-list", "--parents", "-n", "1", commit).split.should eq [commit, head, target]
    yard.git("show", "#{commit}:a.txt").should eq numbered({5 => "five", 12 => "main only", 20 => "vingt\ntwenty\ntrente", 28 => "change only"})
    yard.git("show", "#{commit}:main.txt").should eq "main\n"
    yard.git("show", "#{commit}:change.txt").should eq "change\n"
    yard.git("log", "-1", "--format=%an <%ae>", commit).strip.should eq "ben <ben@users.noreply.github.com>"
    yard.workshop.tip("main").should eq target

    yard.revisions.map { |revision| {revision.number, revision.head_sha, revision.state, revision.author_name} }
      .should eq [{1, head, "ready", "ana"}, {2, commit, "ready", "ben"}]
    yard.reading.clean?.should be_true
    Vintage::Conflicts::Draft.resolved(yard.fresh).should eq({commit => "Conflicts resolved by ben: 1 from main, 1 edited"})
  end

  it "keeps the mode, the line ends and a last line without an end" do
    yard = yard(Files{"run.sh" => "one\r\ntwo\r\nthree"}, Files{"run.sh" => "uno\r\ntwo\r\ntres"}, Files{"run.sh" => "un\r\ntwo\r\ntrois"})
    blob = yard.git("rev-parse", "change:run.sh").strip
    index = File.tempname("index")
    env = {"GIT_INDEX_FILE" => index, "GIT_AUTHOR_NAME" => "a", "GIT_AUTHOR_EMAIL" => "a@example.test", "GIT_COMMITTER_NAME" => "a", "GIT_COMMITTER_EMAIL" => "a@example.test"}
    git = ->(args : Array(String)) { Vintage::Git::Command.run(args, dir: yard.workshop.path, env: env).strip }
    git.call(["read-tree", "change"])
    git.call(["update-index", "--add", "--cacheinfo", "100755,#{blob},run.sh"])
    git.call(["update-ref", "refs/heads/change", git.call(["commit-tree", git.call(["write-tree"]), "-p", "change", "-m", "Run it"])])
    File.delete?(index)
    Vintage::Reviews::Submit.new.revise(yard.fresh, Fixtures.author(yard.ana))

    commit = yard.resolve(yard.ben, {"change_first", ""}, {"edit", "drei"})
    yard.git("ls-tree", commit, "run.sh").should start_with "100755 "
    yard.git("show", "#{commit}:run.sh").should eq "un\r\nuno\r\ntwo\r\ndrei"
  end

  it "pushes nothing when either branch moved, and keeps the answers whose lines are the same" do
    yard = yard()
    seen = yard.answer(yard.ben, {"main", ""}, {"change", ""})
    yard.workshop.commit("main", "Twenty again", Files{"a.txt" => numbered({5 => "five", 12 => "main only", 20 => "score"})})
    head = yard.workshop.tip("change")
    expect_raises(Vintage::Conflicts::Commit::Refused, /main moved while you were deciding/) { yard.commit(yard.ben, seen) }
    yard.workshop.tip("change").should eq head
    left = yard.reading
    draft = Vintage::Conflicts::Draft.find(yard.fresh, yard.ben)
    Vintage::Conflicts::Draft.answers(draft, left).keys.should eq [left.regions.keys.first]
    expect_raises(Vintage::Conflicts::Commit::Refused, "1 conflict is still undecided.") { yard.commit(yard.ben, left) }

    # The author pushed, and Vintage has not read it yet.
    seen = yard.answer(yard.ben, {"main", ""}, {"change", ""})
    moved = yard.workshop.commit("change", "More", Files{"b.txt" => "b\n"})
    expect_raises(Vintage::Conflicts::Commit::Refused, /change moved/) { yard.commit(yard.ben, seen) }
    yard.workshop.tip("change").should eq moved
  end

  it "never overwrites a push that arrives at the last moment" do
    yard = yard()
    head = yard.workshop.tip("change").not_nil!
    mirror = Vintage::Git::Mirror.for(yard.repository)
    remote = Vintage::Hosts.current.remote(yard.organization, yard.repository)
    commit = mirror.commit_tree(mirror.tree(head), [head], "Late", "ben", "ben@example.test")
    moved = yard.workshop.commit("change", "Faster", Files{"b.txt" => "b\n"})
    mirror.advance(remote, commit, "change", head).should be_false
    yard.workshop.tip("change").should eq moved
    expect_raises(Vintage::Git::Error) { mirror.advance(remote, commit, "vintage/landing/1", head) }
  end

  it "says why the Git host refused the commit, and keeps the answers as a draft" do
    yard = yard()
    hook = File.join(yard.workshop.path, "hooks", "pre-receive")
    Dir.mkdir_p(File.dirname(hook))
    File.write(hook, "#!/bin/sh\nexit 1\n", perm: 0o755)
    seen = yard.answer(yard.ben, {"main", ""}, {"edit", "mine"})
    expect_raises(Vintage::Conflicts::Commit::Refused, /GitHub refused the commit: pre-receive hook declined/) { yard.commit(yard.ben, seen) }
    Vintage::Conflicts::Draft.typed?(yard.fresh).should be_false
    yard.revisions.size.should eq 1

    File.delete(hook)
    yard.commit(yard.ben, seen)
    yard.revisions.size.should eq 2
  end

  it "makes one revision when GitHub tells about the push as well, before or after" do
    yard = yard()
    yard.resolve(yard.ben, {"main", ""}, {"change", ""})
    yard.pushed
    yard.revisions.map(&.number).should eq [1, 2]

    yard.workshop.commit("main", "Again", Files{"a.txt" => numbered({5 => "five", 12 => "main only", 20 => "score"})})
    Vintage::Conflicts::Detect.run(yard.repository.id.not_nil!)
    seen = yard.answer(yard.ben, {"main", ""})
    raced = Raced.new(yard.organization, yard.repository, yard.fresh, yard.ben, Vintage::Repositories::Visibility.everything)
    raced.told = -> { yard.pushed }
    raced.run(seen.head, seen.target, true)
    yard.revisions.map { |revision| {revision.number, revision.state} }.should eq [{1, "ready"}, {2, "ready"}, {3, "ready"}]
    yard.revisions.last.head_sha.should eq yard.workshop.tip("change")
  end

  it "lets whoever only chose between the lines approve" do
    yard = yard()
    yard.resolve(yard.ben, {"main", ""}, {"change_first", ""})
    yard.refusal(yard.ben).should be_nil
  end

  it "does not let whoever wrote some lines approve, in any later revision" do
    yard = yard()
    yard.resolve(yard.ben, {"main", ""}, {"edit", "mine"})
    yard.refusal(yard.ben).should eq Vintage::Reviews::Approve::TYPED
    yard.workshop.commit("change", "More", Files{"b.txt" => "b\n"})
    Vintage::Reviews::Submit.new.revise(yard.fresh, Fixtures.author(yard.ana))
    yard.revisions.size.should eq 3
    yard.refusal(yard.ben).should eq Vintage::Reviews::Approve::TYPED
  end

  it "takes the same conflicts back from the agent that was asked to resolve them" do
    yard = yard()
    agent, _token = Fixtures.agent(yard.organization, yard.ana)
    Review.where(id: yard.review.id.not_nil!).update_all(author_kind: Review::AGENT, agent_id: agent.id)
    task = Vintage::Agents::Tasks.repair(yard.fresh, AgentTask::CONFLICT, "Resolve it").not_nil!
    yard.resolve(yard.ben, {"main", ""}, {"main", ""})
    AgentTask.find!(task.id.not_nil!).failure.should eq "Withdrawn by @ben."
  end

  it "lands once approved, when landing was asked for before" do
    yard = yard()
    yard.repository.landing_enabled = true
    yard.repository.ci_mode = "none"
    yard.repository.save!
    Vintage::Reviews::Approve.give(yard.fresh, yard.revisions.last, yard.ben)
    Vintage::Landing::Queue.request(yard.organization, yard.fresh, yard.repository, "ben")
    LandingEntry.where(review_id: yard.review.id.not_nil!).first!.state.should eq LandingEntry::CONFLICT

    yard.resolve(yard.ben, {"main", ""}, {"change", ""})
    yard.fresh.status.should eq Review::OPEN
    Vintage::Reviews::Approve.give(yard.fresh, yard.revisions.last, yard.ben)
    yard.fresh.status.should eq Review::LANDED
    yard.git("show", "main:a.txt").should eq numbered({5 => "five", 12 => "main only", 20 => "vingt", 28 => "change only"})
  end

  it "does not commit where there is no branch of the author's to commit to" do
    yard = yard()
    refusal = ->(source : String?) do
      review = yard.fresh
      review.source_ref = source
      Vintage::Conflicts::Commit.refusal(review, yard.repository, yard.reading, true)
    end
    refusal.call("change").should be_nil
    refusal.call(nil).not_nil!.should contain "follows a commit"
    refusal.call("vintage/revert/abc").should eq "Vintage does not commit to vintage/revert/abc."
    refusal.call("main").should eq "Vintage does not commit to main."
    Vintage::Conflicts::Commit.refusal(yard.fresh, yard.repository, yard.reading, false).not_nil!.should contain "write access"
  end

  it "shows a file once all of its conflicts are decided, as it differs from main" do
    yard = yard()
    reading = yard.reading
    first, second = reading.regions.keys
    answers = {first => Vintage::Conflicts::Answer.new("main")}
    Vintage::Conflicts::Resolution.new(yard.repository, reading, answers).changes.should be_empty
    whole = Vintage::Conflicts::Resolution.new(yard.repository, reading, answers.merge({second => Vintage::Conflicts::Answer.new("change")}))
    whole.done?.should be_true
    lines = whole.changes.flat_map(&.hunks).flat_map(&.lines).reject(&.kind.context?).map(&.text)
    lines.should eq ["twenty", "vingt", "line 28", "change only"]
  end
end
