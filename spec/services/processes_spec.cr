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
end
