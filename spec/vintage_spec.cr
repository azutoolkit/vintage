require "./spec_helper"

describe Vintage do
  it "has a version" do
    Vintage::VERSION.should_not be_empty
  end

  it "mounts no development handlers outside development" do
    # CRYSTAL_ENV is "test" here (spec_helper); DevDashboard and PerformanceMonitor are for development only
    Vintage.dev_handlers.should be_empty
  end

  it "keeps the request pipeline in place" do
    Vintage.handlers.map(&.class).should contain(Azu::Handler::Rescuer)
  end
end
