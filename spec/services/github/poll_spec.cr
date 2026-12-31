require "../../spec_helper"

private record Yard, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

# A host that runs a block the first time a round asks it for a token: a moment inside the round.
private class WatchedHost < TokenHost
  def initialize(host : Vintage::Hosts::Local, &@inside : ->)
    super(host)
    @asked = false
  end

  def api_token(organization : Organization) : String?
    unless @asked
      @asked = true
      @inside.call
    end
    super
  end
end

# acme/platform on a host with an installation token, where no webhook arrives and CI answers only when asked.
private def yard(mirror : Bool = false) : Yard
  local = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: false)
  Vintage::Hosts.current = TokenHost.new(local)
  Fixtures.app
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform", "quiet"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.pull_requests = mirror
  repository.save!
  workshop = Vintage::Hosts::Workshop.for(local, repository)
  workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => "line 1\nline 2\n"})
  Yard.new(organization, ana, ben, repository, workshop)
end

private def opened(yard : Yard, branch : String = "greeting") : Review
  yard.workshop.commit(branch, "Greet", {"src/#{branch}.rb" => "puts :hello\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Greet people", branch).review
end

private def poll : Int32
  Vintage::GitHub::Poll.run(github, Vintage::Hosts.current)
end

describe Vintage::GitHub::Poll do
  it "lets a batch land on a check that no webhook told about" do
    yard = yard()
    review = opened(yard)
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, yard.ben)
    Vintage::Landing::Queue.request(yard.organization, Review.find!(review.id.not_nil!), yard.repository, "ben")
    Vintage::Background.land(yard.repository.id.not_nil!)
    tip = LandingBatch.find_by!(repository_id: yard.repository.id.not_nil!, state: LandingBatch::TESTING).tip_sha.not_nil!

    poll.should eq 0
    Review.find!(review.id.not_nil!).status.should eq Review::OPEN

    github.checks[tip] = [Vintage::GitHub::CommitCheck.new("ci", "pending"), Vintage::GitHub::CommitCheck.new("vintage/review", "pending")]
    poll.should eq 1
    Check.where(sha: tip).all.map(&.name).should eq ["ci"]
    Review.find!(review.id.not_nil!).status.should eq Review::OPEN

    github.checks[tip] = [Vintage::GitHub::CommitCheck.new("ci", "passed")]
    poll.should eq 1
    Review.find!(review.id.not_nil!).status.should eq Review::LANDED
    yard.workshop.tip("main").should eq tip
    poll.should eq 0
  end

  it "keeps the runs of a commit under test for the Insights page, under the branch CI ran on" do
    yard = yard()
    review = opened(yard)
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, yard.ben)
    Vintage::Landing::Queue.request(yard.organization, Review.find!(review.id.not_nil!), yard.repository, "ben")
    Vintage::Background.land(yard.repository.id.not_nil!)
    batch = LandingBatch.find_by!(repository_id: yard.repository.id.not_nil!, state: LandingBatch::TESTING)
    at = Time.utc(2026, 12, 19, 10, 0, 0)
    ran = ->(id : Int64, conclusion : String) { Vintage::GitHub::FinishedRun.new(id, 7_i64, "ci", conclusion, at, at + 3.minutes) }
    github.checks[batch.tip_sha] = [Vintage::GitHub::CommitCheck.new("ci", "passed", nil, ran.call(1_i64, "success"))]
    opened(yard, "another") # a repository with nothing open is not asked about
    2.times { poll }

    CheckRun.all.map { |run| {run.github_id, run.branch, run.sha} }.should eq [{1_i64, batch.ref, batch.tip_sha}]
    Review.find!(review.id.not_nil!).status.should eq Review::LANDED

    # The commit is the default branch's now, and CI ran on it once more.
    github.checks[batch.tip_sha] = [Vintage::GitHub::CommitCheck.new("ci", "passed", nil, ran.call(2_i64, "success"))]
    poll
    CheckRun.order(github_id: :asc).all.map(&.branch).should eq [batch.ref, "main"]
  end

  it "gives a review a revision when its branch moved, once" do
    yard = yard()
    review = opened(yard)
    poll.should eq 0

    tip = yard.workshop.commit("greeting", "More", {"src/greeting.rb" => "puts :hi\n"})
    poll.should eq 1
    poll.should eq 0

    revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    revisions.size.should eq 2
    revisions.last.head_sha.should eq tip
  end

  it "adopts a pull request nobody told about, once" do
    yard = yard(mirror: true)
    tip = yard.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    github.open_pull("acme/platform", "Fix the thing", "fix", tip)

    poll.should eq 1
    poll.should eq 0

    Review.count.should eq 1
    Review.first!.pull_number.should eq 1
  end

  it "asks only about repositories with something in flight, and nothing where no GitHub stands behind the host" do
    yard = yard()
    Vintage::GitHub::Poll.repositories.should be_empty
    opened(yard)
    Vintage::GitHub::Poll.repositories.map(&.name).should eq ["platform"]

    Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
    before = github.calls.size
    poll.should eq 0
    github.calls.size.should eq before
  end

  it "keeps going when GitHub refuses one repository" do
    yard = yard(mirror: true)
    github.failure = Vintage::GitHub::Error.new(502, "GitHub answered 502")
    poll.should eq 0
  end

  # The pool rolls such a connection back and lends it again, and the lock used to stay with it.
  it "does not keep later rounds out when its lock cannot be given back" do
    yard = yard()
    opened(yard)
    pool = VintageDB.source.as(CQL::Postgres::EngineSource).engine.pool
    inside = false
    host = WatchedHost.new(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: false)) do
      # The one connection in use is the round's own, with its lock. An aborted transaction refuses the unlock, as a
      # cancelled query or a timeout would.
      pool.@in_use.size.should eq 1
      connection = pool.@in_use.first
      connection.exec("BEGIN")
      expect_raises(Exception) { connection.exec("SELECT 1 / 0") }
      inside = true
    end

    failure = begin
      Vintage::GitHub::Poll.run(github, host)
      nil
    rescue ex
      ex
    end
    inside.should be_true

    DB.connect(ENV["DATABASE_URL"]) do |other|
      other.query_one("SELECT pg_try_advisory_lock($1)", Vintage::GitHub::Poll::LOCK, as: Bool).should be_true
      other.exec("SELECT pg_advisory_unlock($1)", Vintage::GitHub::Poll::LOCK)
    end
    failure.should be_nil

    yard.workshop.commit("greeting", "More", {"src/greeting.rb" => "puts :hi\n"})
    poll.should eq 1
  end

  it "asks often where GitHub cannot reach this Vintage, seldom where it can, and never when told not to" do
    saved = {ENV["APP_URL"]?, ENV["GITHUB_POLL_SECONDS"]?}
    begin
      ENV.delete("GITHUB_POLL_SECONDS")
      ENV["APP_URL"] = "http://localhost:4000"
      Vintage::GitHub::Poll.interval.should eq 30.seconds
      ENV["APP_URL"] = "https://vintage.example.com"
      Vintage::GitHub::Poll.interval.should eq 10.minutes
      ENV["GITHUB_POLL_SECONDS"] = "90"
      Vintage::GitHub::Poll.interval.should eq 90.seconds
      ENV["GITHUB_POLL_SECONDS"] = "1"
      Vintage::GitHub::Poll.interval.should eq 10.seconds
      ENV["GITHUB_POLL_SECONDS"] = "0"
      Vintage::GitHub::Poll.interval.should be_nil
    ensure
      saved[0] ? (ENV["APP_URL"] = saved[0].not_nil!) : ENV.delete("APP_URL")
      saved[1] ? (ENV["GITHUB_POLL_SECONDS"] = saved[1].not_nil!) : ENV.delete("GITHUB_POLL_SECONDS")
    end
  end
end
