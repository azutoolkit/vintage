require "../spec_helper"

# Seen on 2026-12-31: ten jobs each held a connection for its advisory lock and asked for a second one, the pool had ten,
# and every job failed after ten seconds, to be tried again into the same.
describe "a burst of jobs that take an advisory lock" do
  it "goes through, however many of them run at once" do
    names = (1..12).map { |n| "app-#{n}" }
    organization = Fixtures.organization("acme", repositories: names)
    repositories = names.map { |name| Fixtures.repository(organization, name).id.not_nil! }

    # What a queue does whose workers were raised (JoobQUI can, while the worker runs): three jobs per connection.
    jobs = {VintageDB.pool_stats.max * 3, 24}.max
    ended = Channel(Exception?).new(jobs)
    jobs.times do |n|
      spawn do
        if n.even?
          Vintage::MirrorPullRequestJob.new(n.to_i64 + 1).perform
        else
          Vintage::LandRepositoryJob.new(repositories[n % repositories.size]).perform
        end
        ended.send(nil)
      rescue ex
        ended.send(ex)
      end
    end

    failures = Array.new(jobs) { ended.receive }.compact.map { |ex| "#{ex.class}: #{ex.message}" }
    failures.tally.should be_empty

    held = VintageDB.exec_query do |connection|
      connection.query_one("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND " \
                           "database = (SELECT oid FROM pg_database WHERE datname = current_database())", as: Int64)
    end
    held.should eq 0
  end
end
