require "../../spec_helper"

private NOW = Time.utc(2026, 12, 19, 12, 0, 0)

private def platform(id : Int64 = 1_i64, name : String = "platform") : Repository
  repository = Repository.new(1_i64, id, name, "acme/#{name}")
  repository.id = id
  repository
end

# Attempts in memory: the builder only computes, so nothing here touches the database.
private class Runs
  getter attempts = [] of Vintage::Insights::CI::Attempt
  getter repositories : Array(Repository)

  def initialize(@repositories = [platform])
  end

  # Check `name` on commit `sha`, started `ago` and finished `took` later.
  def add(sha : String, conclusion : String, ago : Time::Span, took : Time::Span = 5.minutes, name : String = "test",
          branch : String = "main", suite : Int64 = 1_i64, repository : Int64 = 1_i64) : Nil
    @attempts << Vintage::Insights::CI::Attempt.new(@attempts.size + 1_i64, repository, suite, sha, branch, name,
      Vintage::Insights::CI::Outcome.of(conclusion), NOW - ago, NOW - ago + took)
  end

  def summary(days : Int32 = 7) : Vintage::Insights::CI::Summary
    Vintage::Insights::CI::Builder.new(@repositories, @attempts, Vintage::Insights::Window.last(days, NOW)).summary
  end
end

describe Vintage::Insights::CI do
  it "counts a push as passed when every check passed the first time" do
    runs = Runs.new
    runs.add("a", "success", 3.hours, name: "lint")
    runs.add("a", "success", 3.hours, name: "test")
    runs.add("b", "success", 2.hours, name: "lint")
    runs.add("b", "failure", 2.hours, name: "test")

    now = runs.summary.now
    now.rounds.should eq 2
    now.passed.should eq 1
    now.passed_share.should eq 50
    now.flaky.should eq 0
  end

  it "keeps the first answer of a check that was run again, and calls the commit flaky" do
    runs = Runs.new
    runs.add("a", "failure", 5.hours)
    runs.add("a", "success", 3.hours)

    summary = runs.summary
    summary.now.rounds.should eq 1
    summary.now.passed.should eq 0
    summary.now.flaky_share.should eq 100
    summary.now.times.median.should eq 5.minutes # not the two hours until someone pressed "re-run"
    summary.suspects.map { |each| {each.name, each.failed, each.runs, each.flaky} }.should eq [{"test", 1, 1, 1}]
  end

  it "does not call a check flaky that kept failing, or two workflows that name a check the same" do
    runs = Runs.new
    2.times { |index| runs.add("a", "failure", (5 - index).hours) }
    runs.add("b", "failure", 1.hour, name: "build", suite: 1_i64)
    runs.add("b", "success", 1.hour, name: "build", suite: 2_i64)

    runs.summary.now.flaky.should eq 0
  end

  it "counts neither a cancelled push nor one whose checks were all skipped" do
    runs = Runs.new
    runs.add("a", "success", 3.hours, name: "lint")
    runs.add("a", "cancelled", 3.hours, name: "test")
    runs.add("b", "skipped", 2.hours)
    runs.add("c", "success", 1.hour, name: "lint")
    runs.add("c", "neutral", 1.hour, name: "test")

    now = runs.summary.now
    now.rounds.should eq 1
    now.passed.should eq 1
  end

  it "counts a push that failed although its other checks were cancelled" do
    runs = Runs.new
    runs.add("a", "failure", 3.hours, name: "lint")
    runs.add("a", "cancelled", 3.hours, name: "test")

    runs.summary.now.passed_share.should eq 0
  end

  it "measures from the first check that started to the last that finished" do
    runs = Runs.new
    runs.add("a", "success", 60.minutes, 2.minutes, name: "lint")
    runs.add("a", "success", 57.minutes, 12.minutes, name: "test") # a workflow that waited for the first

    runs.summary.now.times.median.should eq 15.minutes
  end

  it "counts what a push started, not what a schedule or a person ran on its commit later" do
    runs = Runs.new
    runs.add("a", "success", 30.hours, suite: 1_i64)
    runs.add("a", "success", 30.hours - 12.minutes, name: "deploy", suite: 2_i64) # started by the first
    runs.add("a", "failure", 10.hours, name: "backup", suite: 3_i64)
    runs.add("a", "failure", 9.hours, name: "backup", suite: 4_i64)

    summary = runs.summary
    summary.now.rounds.should eq 1
    summary.now.passed.should eq 1
    summary.now.times.median.should eq 17.minutes
    summary.suspects.should be_empty
    summary.broken.should be_empty
  end

  it "leaves out the commits pushed only to ask CI something: proofs and bisects" do
    runs = Runs.new
    runs.add("a", "failure", 3.hours, branch: "vintage/landing/proof-12-1-without")
    runs.add("b", "failure", 3.hours, branch: "vintage/landing/bisect-4-abcdef")
    runs.add("c", "success", 3.hours, branch: "vintage/landing/12")

    runs.summary.now.passed_share.should eq 100
    runs.summary.now.rounds.should eq 1
  end

  it "counts only the checks a repository says must pass" do
    repository = platform
    repository.required_checks = "test\n"
    runs = Runs.new([repository])
    runs.add("a", "success", 3.hours, name: "test")
    runs.add("a", "failure", 3.hours, name: "nice to have")

    runs.summary.now.passed_share.should eq 100
    runs.summary.suspects.should be_empty
  end

  it "says how long the default branch failed, over all the commits that kept it failing" do
    runs = Runs.new
    runs.add("a", "failure", 10.hours)
    runs.add("b", "failure", 8.hours)
    runs.add("c", "success", 7.hours, name: "lint") # another check does not repair it
    runs.add("d", "success", 6.hours)
    runs.add("e", "failure", 5.hours, branch: "feature")

    summary = runs.summary
    summary.now.recovery.count.should eq 1
    summary.now.recovery.median.should eq 4.hours
    summary.broken.should be_empty
  end

  it "does not take a slow run of an older commit for a repair" do
    runs = Runs.new
    runs.add("older", "success", 60.minutes, 30.minutes)
    runs.add("newer", "failure", 50.minutes, 2.minutes)

    runs.summary.broken.size.should eq 1
    runs.summary.now.recovery.count.should eq 0
  end

  it "says which default branch fails now, and since when, but not for a check that is gone" do
    runs = Runs.new([platform, platform(2_i64, "docs")])
    runs.add("a", "failure", 3.hours, 1.hour)
    runs.add("b", "failure", 9.days, repository: 2_i64)

    broken = runs.summary(30).broken
    broken.map { |each| {each.repository.name, each.since} }.should eq [{"platform", 2.hours}]
  end

  it "compares with as many days before, and with nothing when CI did nothing then" do
    runs = Runs.new
    runs.add("a", "success", 1.hour)
    runs.summary.before.passed_share.should be_nil
    runs.summary.before.times.median.should be_nil

    runs.add("b", "failure", 8.days)
    runs.add("c", "failure", 20.days)
    runs.summary.before.rounds.should eq 1
    runs.summary.before.passed_share.should eq 0
    runs.summary.now.rounds.should eq 1
  end

  it "gives a column for each day, or each week of a quarter, also when CI did nothing" do
    runs = Runs.new
    runs.add("a", "success", 1.hour)
    runs.add("b", "failure", 2.days)

    days = runs.summary.buckets
    days.size.should eq 7
    days.map { |bucket| bucket.passed + bucket.failed }.should eq [0, 0, 0, 0, 1, 0, 1]
    days.last.last.should eq NOW.at_beginning_of_day
    days[5].times.median.should be_nil

    runs.summary(30).buckets.size.should eq 30
    weeks = runs.summary(90).buckets
    weeks.size.should eq 13
    {weeks.last.passed, weeks.last.failed}.should eq({1, 1})
    weeks.last.first.should eq NOW.at_beginning_of_day - 6.days
    weeks.first.first.should eq NOW.at_beginning_of_day - 89.days
  end

  it "lists the checks that failed most first, five at most" do
    runs = Runs.new
    %w[a b c d e f].each_with_index do |name, index|
      (index + 1).times { |round| runs.add("#{name}#{round}", "failure", (20 - round).hours, name: name, branch: "x") }
      runs.add("fine#{name}", "success", 1.hour, name: name, branch: "x")
    end

    runs.summary.suspects.map(&.name).should eq %w[f e d c b]
    runs.summary.suspects.first.failed_share.should eq 86
  end

  it "has nothing to say about no runs" do
    summary = Runs.new.summary
    summary.now.rounds.should eq 0
    summary.now.passed_share.should be_nil
    summary.buckets.size.should eq 7
  end
end

describe Vintage::Insights::CiChart do
  it "names whole numbers on an axis, from 0 to at least the highest value" do
    Vintage::Insights::CiChart.ticks(0.0).should eq [0, 1]
    Vintage::Insights::CiChart.ticks(3.0).should eq [0, 1, 2, 3]
    Vintage::Insights::CiChart.ticks(7.2).should eq [0, 2, 4, 6, 8]
    Vintage::Insights::CiChart.ticks(143.0).should eq [0, 50, 100, 150]
  end

  it "stands a column on the baseline and keeps one failure among many visible" do
    failed, passed = Vintage::Insights::CiChart.stack(1, 500, 600)
    failed.not_nil!.height.should eq 2
    (failed.not_nil!.y + failed.not_nil!.height).should eq Vintage::Insights::CiChart::BASE
    (passed.not_nil!.y + passed.not_nil!.height).should eq failed.not_nil!.y - Vintage::Insights::CiChart::GAP
    Vintage::Insights::CiChart.stack(0, 0, 1).should eq({nil, nil})
  end

  it "says how a figure moved in words, and nothing without a period to compare with" do
    words = Vintage::Insights::Words
    words.points(90, 85, "better", "worse", 30).should eq "5 points better than the 30 days before"
    words.points(84, 85, "better", "worse", 30).should eq "1 point worse than the 30 days before"
    words.points(85, 85, "better", "worse", 7).should eq "Same as the 7 days before"
    words.points(85, nil, "better", "worse", 7).should be_nil
    words.faster(5.minutes, 9.minutes, 7).should eq "4 min faster than the 7 days before"
    words.faster(3.hours, 1.hour, 7).should eq "2 h slower than the 7 days before"
    words.faster(3.hours, nil, 7).should be_nil
  end
end
