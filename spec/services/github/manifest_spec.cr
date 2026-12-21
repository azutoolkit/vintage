require "../../spec_helper"

describe Vintage::GitHub::Manifest do
  it "describes an app that sends everything back to this Vintage" do
    manifest = JSON.parse(Vintage::GitHub::Manifest.document("Vintage (acme)"))
    base = Vintage::GitHub::Manifest.app_url
    manifest["redirect_url"].should eq "#{base}/setup/github/callback"
    manifest["callback_urls"].as_a.map(&.as_s).should eq ["#{base}/auth/github/callback"]
    manifest["setup_url"].should eq "#{base}/setup/installed"
    manifest["public"].as_bool.should be_false
    manifest["default_permissions"]["contents"].should eq "write"
    # Without it GitHub refuses a landing branch that changes a file in .github/workflows.
    manifest["default_permissions"]["workflows"].should eq "write"
    manifest["default_permissions"]["members"].should eq "read"
  end

  it "knows which addresses GitHub cannot deliver webhooks to" do
    %w[http://localhost:4000 http://127.0.0.1:4010 http://[::1]:4000 http://vintage:4000 http://vintage.local
      http://10.0.0.5 http://192.168.1.20:4000 http://172.16.0.9 http://169.254.1.1 http://app.internal http://x.test
      not-a-url].each do |url|
      Vintage::GitHub::Manifest.reachable?(url).should be_false
    end
    %w[https://vintage.example.com https://vintage.example.com:8443 http://172.32.0.1 https://8.8.8.8].each do |url|
      Vintage::GitHub::Manifest.reachable?(url).should be_true
    end
  end

  # GitHub refuses a manifest that names a webhook address it cannot reach, switched off or not ("Hook url is
  # not supported because it isn't reachable over the public Internet (localhost)").
  it "names no webhook and asks for no events where GitHub could not deliver them" do
    saved = ENV["APP_URL"]?
    begin
      ENV["APP_URL"] = "http://localhost:4000"
      local = JSON.parse(Vintage::GitHub::Manifest.document("Vintage (acme)"))
      local["hook_attributes"]?.should be_nil
      local["default_events"]?.should be_nil
      local.to_json.should_not contain "webhooks/github"
      local["default_permissions"]["pull_requests"].should eq "write"

      ENV["APP_URL"] = "https://vintage.example.com"
      remote = JSON.parse(Vintage::GitHub::Manifest.document("Vintage (acme)"))
      remote["hook_attributes"]["url"].should eq "https://vintage.example.com/webhooks/github"
      remote["hook_attributes"]["active"].as_bool.should be_true
      remote["default_events"].as_a.map(&.as_s).should contain "pull_request"
    ensure
      saved ? (ENV["APP_URL"] = saved) : ENV.delete("APP_URL")
    end
  end

  it "posts to the organization's settings, or the person's own" do
    Vintage::GitHub::Manifest.create_url("acme", "s t").should eq "https://github.com/organizations/acme/settings/apps/new?state=s+t"
    Vintage::GitHub::Manifest.create_url(nil, "x").should eq "https://github.com/settings/apps/new?state=x"
  end

  it "accepts GitHub logins only" do
    %w[acme acme-labs a A1-b2].each { |login| Vintage::GitHub::Manifest.valid_login?(login).should be_true }
    ["", "-acme", "acme-", "ac--me", "acme/x", "acme labs", "a" * 40, "../x"].each do |login|
      Vintage::GitHub::Manifest.valid_login?(login).should be_false
    end
  end
end
