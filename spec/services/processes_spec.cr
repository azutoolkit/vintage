require "../spec_helper"

describe Vintage::Processes do
  it "ends every process when one of them ends" do
    started = Time.instant
    status = Vintage::Processes.supervise([{"/bin/sh", ["-c", "exit 3"]}, {"/bin/sleep", ["60"]}])
    status.should eq 1
    (Time.instant - started).should be < 10.seconds
  end

  it "lists the command that runs everything in one container" do
    Vintage::Processes.usage.should contain "all"
  end
end
