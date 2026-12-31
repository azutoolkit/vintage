require "../spec_helper"

describe Vintage::Processes do
  it "ends every process when one of them ends" do
    started = Time.instant
    status = Vintage::Processes.supervise([{"/bin/sh", ["-c", "exit 3"]}, {"/bin/sleep", ["60"]}])
    status.should eq 1
    (Time.instant - started).should be < 10.seconds
  end

  it "says whether the mirrors can be kept in a directory" do
    directory = File.join(SCRATCH, "probe", "mirrors")
    Vintage::Processes.writable?(directory).should be_true
    Dir.children(directory).should be_empty
    Vintage::Processes.writable?("/proc/vintage-mirrors").should be_false
  end

  it "lists the worker, with the queues it serves, where a JoobQUI console looks for it" do
    id = "#{System.hostname}:#{Process.pid}"
    listed = -> { JoobQ::WorkerRegistry.all.find { |worker| worker.id == id } }
    registry = Vintage::Processes.register_worker
    begin
      deadline = Time.instant + 5.seconds
      until listed.call || Time.instant > deadline
        sleep 20.milliseconds
      end
      listed.call.should_not be_nil
      listed.call.try(&.queues).should eq JoobQ.queues.keys
    ensure
      registry.stop
    end
    listed.call.should be_nil
  end

  it "leaves connections to the jobs that hold one for their lock" do
    holding = %w[landing pulls].sum { |queue| JoobQ.config.queue_configs[queue][:workers] * JoobQ.config.worker_batch_size }
    holding += 1 # the poll of GitHub
    # Half of what `DATABASE_POOL_SIZE` is unless someone sets it (src/initializers/cql_config.cr); the specs use fewer.
    holding.should be <= 5
  end

  it "reads as many revisions at once as the queue has workers" do
    JoobQ.config.worker_batch_size.should eq 1
  end

  it "lists the command that runs everything in one container" do
    Vintage::Processes.usage.should contain "all"
  end
end
