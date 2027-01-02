require "../spec_helper"

private def run(name : String) : String
  String.build { |output| Azu::App.default.tasks.run(name, output: output) }
end

describe "the tasks a listed person may run in production" do
  it "are these two and no other" do
    Azu::App.default.tasks.all.select(&.remote?).map(&.name).should eq(%w[github:poll landing:sweep])
  end

  it "ask GitHub, and look at the landing queues" do
    run("github:poll").should start_with "0 repositories had news."
    run("landing:sweep").should start_with "Looked at 0 landing queues."
  end

  it "say so while landing is on hold" do
    Azu::Features.with(:landing, false) { run("landing:sweep").should eq "#{Vintage::Landing::Hold::SENTENCE}\n" }
  end
end
