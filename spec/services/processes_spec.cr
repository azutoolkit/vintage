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

  it "lists the command that runs everything in one container" do
    Vintage::Processes.usage.should contain "all"
  end

  it "announces the worker to a JoobQ console, with the queues it serves" do
    registry = JoobQ::WorkerRegistry.new(id: "vintage-spec-worker")
    Vintage::Processes.announce(registry)
    begin
      found = nil
      50.times do
        found = JoobQ::WorkerRegistry.all.find { |worker| worker.id == "vintage-spec-worker" }
        break if found
        sleep 20.milliseconds
      end
      found.should_not be_nil
      found.not_nil!.queues.should contain "landing"
    ensure
      registry.stop
    end
    JoobQ::WorkerRegistry.all.map(&.id).should_not contain "vintage-spec-worker"
  end
end
