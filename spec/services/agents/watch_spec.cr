require "../../spec_helper"

# The watch as a run on azu/runs, against the specs' Redis: in a namespace of its own, over a pool of its own.
private NAMESPACE = "vintagespec#{Random.rand(1_000_000)}"
# REDIS_URL where it is set (CI's Redis is a service named redis), else REDIS_HOST and REDIS_PORT.
private TRANSPORT = ENV["REDIS_URL"]?.presence.try { |url| JoobQ::RedisStore.new(url: url, pool_size: 10) } || JoobQ::RedisStore.new(pool_size: 10)
private QUIET     = 150.milliseconds

Vintage::Agents::Watch.define("spec-agent-task", QUIET)

private def with_runs(&)
  Azu::Runs.store = JoobQPro::Workflows::Store.new(TRANSPORT.redis, namespace: NAMESPACE)
  worker = Azu::Runs.worker(activity_workers: 2, orchestrators: 1, scheduler: true, transport: TRANSPORT)
  worker.start
  begin
    yield
  ensure
    worker.stop
    forget_namespace
  end
end

private def eventually(what : String, within : Time::Span = 15.seconds, &) : Nil
  deadline = Time.instant + within
  until yield
    raise "#{what} did not happen within #{within}" if Time.instant > deadline
    sleep 25.milliseconds
  end
end

# Leaves nothing of the namespace behind on the specs' Redis.
private def forget_namespace : Nil
  keys = TRANSPORT.redis.keys("joobq_pro:ns:#{NAMESPACE}:*").map(&.to_s)
  TRANSPORT.redis.del(keys) unless keys.empty?
end

describe Vintage::Agents::Watch do
  it "waits while the agent works, then puts the task back in the queue" do
    mchen = Fixtures.user("mchen")
    organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
    repository = Fixtures.repository(organization, "platform")
    workshop = Fixtures.seeded(repository)
    workshop.commit("work", "Change", {"src/app.rb" => "changed\n"}, from: "main")
    agent, _token = Fixtures.agent(organization, mchen)
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "work", "Tidy the app")
    review = Review.find_by!(number: 1)
    revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
    Vintage::Threads::Open.new.call(review, revision, Fixtures.author(mchen), "Keep the old name", instruct: true)
    task = Vintage::Agents::Tasks.claim(agent.id.not_nil!).not_nil!
    # The agent speaks again in a moment (the timer fires on the scheduler's one-second tick), so the first round
    # waits again and a later one acts.
    AgentTask.where(id: task.id.not_nil!).update_all(updated_at: Time.utc + 1500.milliseconds)

    with_runs do
      id = Vintage::Agents::Watch.start(task, QUIET, "spec-agent-task")
      id.should eq "spec-agent-task-#{task.id}-0"
      AgentTask.find!(task.id.not_nil!).run_id.should eq id

      eventually("the release") { AgentTask.find!(task.id.not_nil!).state == AgentTask::QUEUED }
      AgentTask.find!(task.id.not_nil!).releases.should eq 1
      # It waited again at least once (a fresh run of the same watch), and the watch ended after the release.
      eventually("the first round to hand over") { Azu::Runs.state(id).not_nil!.status.to_s.underscore == "continued_as_new" }
      rounds = Azu::Runs.client.list(nil, 0, 20).select(&.workflow_id.starts_with?(id))
      rounds.size.should be > 1
      eventually("the watch to end") do
        Azu::Runs.client.list(nil, 0, 20).select(&.workflow_id.starts_with?(id)).none? { |run| run.status.to_s.underscore == "running" }
      end
    end
  end
end
