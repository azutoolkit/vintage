require "../../spec_helper"

private NOW = Time.utc(2026, 12, 19, 12, 0, 0)

private def need(team : String?, approvals : Int32 = 1) : Vintage::Policy::Need
  Vintage::Policy::Need.new("rule", Vintage::Policy::Need::ORGANIZATION, team, approvals, false, "src changed")
end

private def requirements(needs : Array(Vintage::Policy::Need)) : String
  Vintage::Policy::Requirements.new(needs).to_json
end

# Rows in memory: the builder only computes, so nothing here touches the database.
private class Rows
  getter repository : Repository
  getter reviews = [] of Review
  getter open_reviews = [] of Review
  getter revisions = [] of Revision
  getter approvals = [] of Approval
  getter entries = [] of LandingEntry
  getter members = {} of String => Set(Int64)
  @next = 0_i64

  def initialize
    @repository = Repository.new(1_i64, 1_i64, "platform", "acme/platform")
    @repository.id = 1_i64
  end

  def id : Int64
    @next += 1
  end

  def review(opened : Time, status : String = Review::OPEN, asked : Time? = nil) : Review
    review = Review.new(1_i64, 1_i64, @reviews.size + 1, "Change #{@reviews.size + 1}", "ana", "main")
    review.id = id
    review.created_at = opened
    review.status = status
    review.land_requested_at = asked
    @reviews << review
    @open_reviews << review if status == Review::OPEN
    review
  end

  def revision(review : Review, arrived : Time, needs : Array(Vintage::Policy::Need)) : Revision
    revision = Revision.new(review.id.not_nil!, @revisions.count { |each| each.review_id == review.id } + 1, "branch", "ana")
    revision.id = id
    revision.created_at = arrived
    revision.state = Revision::READY
    revision.requirements = requirements(needs)
    @revisions << revision
    revision
  end

  def approve(revision : Revision, github_user_id : Int64, at : Time) : Nil
    approval = Approval.new(revision.review_id, revision.id.not_nil!, github_user_id, "user#{github_user_id}")
    approval.id = id
    approval.created_at = at
    @approvals << approval
  end

  def land(review : Review, revision : Revision, state : String, started : Time, finished : Time, failure : String? = nil) : LandingEntry
    entry = LandingEntry.new(1_i64, 1_i64, review.id.not_nil!, revision.id.not_nil!, "@ana")
    entry.id = id
    entry.state = state
    entry.failure = failure
    entry.created_at = started
    entry.finished_at = finished
    @entries << entry
    entry
  end

  def team(slug : String, ids : Array(Int64)) : Nil
    @members[slug] = ids.to_set
  end

  def report(days : Int32 = 30, supervisors = {} of Int64 => Int64) : Vintage::Insights::Report
    data = Vintage::Insights::Data.new([@repository], @reviews, @open_reviews, [] of Review, @revisions, @approvals,
      @entries, Vintage::Policy::Teams.new(@members), supervisors, Set(Int64).new)
    Vintage::Insights::Report.build(data, Vintage::Insights::Window.last(days, NOW), NOW)
  end
end

describe Vintage::Insights::Times do
  it "gives the median and the 90th percentile by nearest rank" do
    times = Vintage::Insights::Times.of((1..10).map(&.hours).reverse)
    times.count.should eq 10
    times.median.should eq 5.hours
    times.p90.should eq 9.hours
  end

  it "gives nothing for no durations, and reads a negative one as zero" do
    Vintage::Insights::Times.of([] of Time::Span).median.should be_nil
    Vintage::Insights::Times.of([-3.minutes]).median.should eq Time::Span.zero
  end
end

describe Vintage::Insights::Report do
  it "counts a review approved when the approval that met its policy came, not at the first approval" do
    rows = Rows.new
    rows.team("owners", [20_i64])
    review = rows.review(NOW - 3.days, Review::LANDED, asked: NOW - 2.days + 3.hours)
    revision = rows.revision(review, NOW - 3.days, [need("owners")])
    rows.approve(revision, 10_i64, NOW - 3.days + 1.hour) # not an owner: does not meet it
    rows.approve(revision, 20_i64, NOW - 2.days)
    rows.land(review, revision, LandingEntry::LANDED, NOW - 2.days + 3.hours, NOW - 2.days + 4.hours)

    flow = rows.report.flows.first
    flow.opened.should eq 1
    flow.landed.should eq 1
    flow.approved.median.should eq 1.day
    flow.asked.median.should eq 3.hours
    flow.landing.median.should eq 1.hour
  end

  it "measures the revision that landed, not an earlier one" do
    rows = Rows.new
    review = rows.review(NOW - 4.days, Review::LANDED)
    first = rows.revision(review, NOW - 4.days, [need(nil)])
    rows.approve(first, 10_i64, NOW - 4.days + 1.hour)
    second = rows.revision(review, NOW - 2.days, [need(nil)])
    rows.approve(second, 10_i64, NOW - 1.day)
    rows.land(review, second, LandingEntry::LANDED, NOW - 1.day, NOW - 1.day + 10.minutes)

    rows.report.flows.first.approved.median.should eq 3.days
  end

  it "counts a revision nobody had to approve as approved when it arrived" do
    rows = Rows.new
    review = rows.review(NOW - 2.days)
    rows.revision(review, NOW - 1.day, [] of Vintage::Policy::Need)

    rows.report.flows.first.approved.median.should eq 1.day
  end

  it "does not count an approval by the agent's own supervisor for a team" do
    rows = Rows.new
    rows.team("owners", [20_i64, 30_i64])
    review = rows.review(NOW - 2.days)
    revision = rows.revision(review, NOW - 2.days, [need("owners")])
    rows.approve(revision, 20_i64, NOW - 2.days + 1.hour)

    rows.report(supervisors: {review.id.not_nil! => 20_i64}).flows.first.approved.count.should eq 0
    rows.report.flows.first.approved.count.should eq 1
  end

  it "leaves out reviews opened before the window" do
    rows = Rows.new
    review = rows.review(NOW - 40.days, Review::LANDED)
    rows.revision(review, NOW - 40.days, [] of Vintage::Policy::Need)

    rows.report(30).flows.first.opened.should eq 0
    rows.report(90).flows.first.opened.should eq 1
  end

  it "counts landings that stopped by reason, the most frequent first" do
    rows = Rows.new
    review = rows.review(NOW - 5.days)
    revision = rows.revision(review, NOW - 5.days, [] of Vintage::Policy::Need)
    failed = Vintage::Landing::Failure.checks_failed(["ci"], [] of String, "abcdef1234")
    2.times { rows.land(review, revision, LandingEntry::FAILED, NOW - 4.days, NOW - 4.days, failed) }
    rows.land(review, revision, LandingEntry::CONFLICT, NOW - 3.days, NOW - 3.days, "It no longer merges.")
    rows.land(review, revision, LandingEntry::CANCELLED, NOW - 2.days, NOW - 2.days, "Taken out of the queue by @ana.")
    rows.land(review, revision, LandingEntry::LANDED, NOW - 1.day, NOW - 1.day)

    landings = rows.report.landings
    landings.landed.should eq 1
    landings.stopped.should eq 3
    landings.cancelled.should eq 1
    landings.stopped_share.should eq 75
    landings.reasons.map { |reason| {reason.kind, reason.count} }.should eq [{"checks", 2}, {"conflict", 1}]
    landings.reasons.first.latest.should eq review
  end

  it "says how long each team took and puts the slowest first" do
    rows = Rows.new
    rows.team("owners", [20_i64])
    rows.team("security", [30_i64])
    review = rows.review(NOW - 3.days, Review::LANDED)
    revision = rows.revision(review, NOW - 3.days, [need("owners"), need("security")])
    rows.approve(revision, 20_i64, NOW - 3.days + 2.hours)
    rows.approve(revision, 30_i64, NOW - 1.day)

    waits = rows.report.waits
    waits.map(&.team).should eq ["security", "owners"]
    waits.first.times.median.should eq 2.days
    waits.last.times.median.should eq 2.hours
  end

  it "counts a review still waiting on a team, and the longest wait now" do
    rows = Rows.new
    rows.team("owners", [20_i64])
    older = rows.review(NOW - 5.days)
    rows.revision(older, NOW - 5.days, [need("owners")])
    newer = rows.review(NOW - 1.day)
    rows.revision(newer, NOW - 1.day, [need("owners")])

    wait = rows.report.waits.first
    wait.team.should eq "owners"
    wait.waiting.should eq 2
    wait.reviews.should eq 2
    wait.longest.not_nil!.review.should eq older
    wait.longest.not_nil!.waited.should eq 5.days
    wait.times.count.should eq 0
  end

  it "puts a team that is still being waited on above one that answers quickly" do
    rows = Rows.new
    rows.team("owners", [20_i64])
    rows.team("security", [30_i64])
    quick = rows.review(NOW - 2.days, Review::LANDED)
    rows.approve(rows.revision(quick, NOW - 2.days, [need("owners")]), 20_i64, NOW - 2.days + 2.hours)
    stuck = rows.review(NOW - 3.days)
    rows.revision(stuck, NOW - 3.days, [need("security")])

    rows.report.waits.map(&.team).should eq ["security", "owners"]
  end

  it "does not count an open need of a revision that was replaced" do
    rows = Rows.new
    rows.team("owners", [20_i64])
    review = rows.review(NOW - 3.days)
    rows.revision(review, NOW - 3.days, [need("owners")])
    rows.revision(review, NOW - 1.day, [] of Vintage::Policy::Need)

    rows.report.waits.should be_empty
  end
end

describe Vintage::Landing::Failure do
  it "sorts every sentence the orchestrator writes into its own reason" do
    sha = "0123456789abcdef"
    {
      {LandingEntry::FAILED, Vintage::Landing::Failure.checks_failed(["ci"], [] of String, sha)}                                                                                         => "checks",
      {LandingEntry::FAILED, Vintage::Landing::Failure.checks_failed(["ci", "lint"], ["ci: 3 failures"], sha)}                                                                           => "checks",
      {LandingEntry::FAILED, Vintage::Landing::Failure.no_checks(sha, 30)}                                                                                                               => "no-checks",
      {LandingEntry::FAILED, Vintage::Landing::Failure.slow(sha, 30)}                                                                                                                    => "slow",
      {LandingEntry::FAILED, Vintage::Landing::Failure.push("main")}                                                                                                                     => "push",
      {LandingEntry::FAILED, Vintage::Landing::Failure.refused("push declined due to repository rule violations")}                                                                       => "refused",
      {LandingEntry::FAILED, Vintage::Landing::Failure.refused("refusing to allow a GitHub App to create or update workflow `.github/workflows/ci.yml` without `workflows` permission")} => "refused",
      {LandingEntry::CONFLICT, Vintage::Landing::Failure.conflict("main", ["src/app.rb"])}                                                                                               => "conflict",
      {LandingEntry::FAILED, Vintage::Landing::Failure.already_there("main")}                                                                                                            => "already",
      # The sentence of landings from before it had a reason of its own.
      {LandingEntry::FAILED, "Nothing is left to land: main already has this change."} => "already",
      {LandingEntry::FAILED, "Something else entirely."}                               => "other",
      {LandingEntry::FAILED, nil}                                                      => "other",
    }.each do |(state, failure), kind|
      Vintage::Landing::Failure.kind(state, failure).should eq kind
    end
  end

  it "keeps the orchestrator's wording" do
    Vintage::Landing::Failure.checks_failed(["ci"], ["ci: 3 failures"], "0123456789").should eq "The check ci failed on 0123456. ci: 3 failures."
    Vintage::Landing::Failure.conflict("main", ["a", "b"]).should eq "It no longer merges into main: a, b conflict."
    Vintage::Landing::Failure.refused("refusing to allow a GitHub App to create or update workflow `.github/workflows/ci.yml` without `workflows` permission")
      .should contain "gives it the Workflows permission (read and write) on GitHub"
    Vintage::Landing::Failure.refused("push declined due to repository rule violations")
      .should start_with "The Git host refused the commit to test: push declined due to repository rule violations. "
  end
end
