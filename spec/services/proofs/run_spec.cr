require "../../spec_helper"

# The build of a proof as a run on azu/runs, against the specs' Redis (a namespace and a pool of its own).
private NAMESPACE = "vintageproof#{Random.rand(1_000_000)}"
# REDIS_URL where it is set (CI's Redis is a service named redis), else REDIS_HOST and REDIS_PORT.
private TRANSPORT = ENV["REDIS_URL"]?.presence.try { |url| JoobQ::RedisStore.new(url: url, pool_size: 10) } || JoobQ::RedisStore.new(pool_size: 10)
private EXPECT    = Vintage::Hosts::Local::EXPECT_FILE

# Leaves nothing of the namespace behind on the specs' Redis.
private def forget_namespace : Nil
  keys = TRANSPORT.redis.keys("joobq_pro:ns:#{NAMESPACE}:*").map(&.to_s)
  TRANSPORT.redis.del(keys) unless keys.empty?
end

describe Vintage::Proofs::Run do
  it "builds a proof on a worker, as the review's agent, once" do
    Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: true)
    ana = Fixtures.user("ana")
    organization = Fixtures.organization("acme", members: [ana], repositories: ["platform"])
    repository = Fixtures.repository(organization, "platform")
    workshop = Fixtures.seeded(repository)
    workshop.commit("main", "Greet", {"src/greet.rb" => "puts \"helo\"\n"})
    workshop.commit("fix", "Fix the greeting", {"src/greet.rb" => "puts \"hello\"\n", EXPECT => "expect src/greet.rb contains hello\n"}, from: "main")
    agent, _token = Fixtures.agent(organization, ana)
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "fix", "Fix the greeting")
    review = Review.find_by!(number: 1)
    Vintage::Proofs.declare(review, Vintage::Proofs.declaration(Proof::FIX, [EXPECT]))
    revision = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first!

    Azu::Runs.store = JoobQPro::Workflows::Store.new(TRANSPORT.redis, namespace: NAMESPACE)
    worker = Azu::Runs.worker(activity_workers: 1, orchestrators: 1, scheduler: true, transport: TRANSPORT)
    worker.start
    begin
      Vintage::Background.inline = false
      proof = Vintage::Proofs.start(review, revision).not_nil!
      Vintage::Background.inline = true
      Proof.find!(proof.id.not_nil!).state.should eq Proof::BUILDING

      id = "proof-#{proof.id}"
      robot = Azu::Auth::Agent.new("agent:#{agent.id}")
      done = Azu::Runs.wait(id, principal: robot, timeout: 15.seconds)
      done.status.should eq "completed"
      done.actor.not_nil!.agent?.should be_true
      Proof.find!(proof.id.not_nil!).state.should eq Proof::PROVED

      # Starting it again does nothing: the id names the run that already built it.
      Vintage::Proofs::Run.start(proof.id.not_nil!).should eq id
      Proof.find!(proof.id.not_nil!).state.should eq Proof::PROVED
    ensure
      Vintage::Background.inline = true
      worker.stop
      forget_namespace
    end
  end
end
