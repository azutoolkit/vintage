require "../../spec_helper"
require "../../../src/db/migrations/20270103090000_create_check_runs"

private SHA = "a" * 40

private def repository : Repository
  Repository.first || Fixtures.repository(Fixtures.organization("acme", repositories: ["platform"]), "platform")
end

private def payload(id : Int64, conclusion : String = "failure", minutes : Int32 = 4, branch : String? = "main", status : String = "completed")
  {action: status == "completed" ? "completed" : "created", repository: {id: repository.github_id},
   check_run: {id: id, name: "test", head_sha: SHA, status: status, conclusion: status == "completed" ? conclusion : nil,
               started_at: "2026-12-19T10:00:00Z", completed_at: status == "completed" ? "2026-12-19T10:#{minutes.to_s.rjust(2, '0')}:00Z" : nil,
               check_suite: {id: 77, head_branch: branch}}}
end

private def deliver(payload, id : String = Random::Secure.hex(6)) : Nil
  body = payload.to_json
  Vintage::Webhooks::Receive.call(body, Vintage::GitHub::Webhook.signature("hook-secret", body), id, "check_run").accepted?.should be_true
end

describe Vintage::Insights::CheckRuns do
  it "keeps both attempts of a check that was run again, while landing sees the latest" do
    Fixtures.app
    deliver payload(1_i64, status: "in_progress")
    CheckRun.count.should eq 0
    deliver payload(1_i64)
    deliver payload(2_i64, "success", 9)

    runs = CheckRun.order(github_id: :asc).all
    runs.map { |run| {run.github_id, run.conclusion, run.branch, run.suite_id} }.should eq [{1_i64, "failure", "main", 77_i64}, {2_i64, "success", "main", 77_i64}]
    runs.last.started_at.should eq Time.utc(2026, 12, 19, 10, 0, 0)
    runs.last.finished_at.should eq Time.utc(2026, 12, 19, 10, 9, 0)
    Check.all.map(&.state).should eq [Check::PASSED]
  end

  it "keeps a run once however often GitHub tells about it" do
    Fixtures.app
    3.times { deliver payload(1_i64) }
    CheckRun.count.should eq 1
  end

  it "takes a run without a branch, and leaves out one without its times" do
    Fixtures.app
    deliver payload(1_i64, branch: nil)
    deliver({action: "completed", repository: {id: repository.github_id},
             check_run: {id: 5, name: "test", head_sha: SHA, status: "completed", conclusion: "success"}})

    CheckRun.all.map(&.branch).should eq [""]
    Check.count.should eq 1
  end

  it "starts with the runs of the deliveries that were kept before the table existed" do
    Fixtures.app
    deliver payload(1_i64, status: "in_progress")
    deliver payload(1_i64)
    deliver payload(1_i64)
    deliver payload(2_i64, "success", 9, branch: nil)
    deliver({action: "completed", repository: {id: repository.github_id}, check_run: {id: 5, name: "\u0000"}})
    deliver({action: "completed", repository: {id: 1}, check_run: payload(9_i64)[:check_run]})
    kept = -> { CheckRun.order(github_id: :asc).all.map { |run| {run.github_id, run.suite_id, run.sha, run.branch, run.name, run.conclusion, run.started_at, run.finished_at} } }
    live = kept.call
    live.size.should eq 2
    CheckRun.where(repository_id: repository.id.not_nil!).delete_all

    2.times { VintageDB.exec(CreateCheckRuns::HISTORY) }

    kept.call.should eq live
  end

  it "reads the period and the one before it, for the repositories it is given" do
    run = ->(id : Int64, at : Time) { Vintage::Insights::CheckRuns.keep(repository, SHA, "main", Vintage::GitHub::FinishedRun.new(id, nil, "test", "success", at, at + 1.minute)) }
    now = Time.utc
    run.call(1_i64, now - 1.day)
    run.call(2_i64, now - 10.days)
    run.call(3_i64, now - 20.days)
    window = Vintage::Insights::Window.last(7, now)

    Vintage::Insights::CI.load([repository], window).size.should eq 2
    Vintage::Insights::CI.load([] of Repository, window).should be_empty
  end
end
