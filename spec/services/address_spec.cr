require "../spec_helper"

private def with_addresses(app : String?, render : String?, &)
  saved = {ENV["APP_URL"]?, ENV["RENDER_EXTERNAL_URL"]?}
  begin
    app ? (ENV["APP_URL"] = app) : ENV.delete("APP_URL")
    render ? (ENV["RENDER_EXTERNAL_URL"] = render) : ENV.delete("RENDER_EXTERNAL_URL")
    yield
  ensure
    saved[0].try { |value| ENV["APP_URL"] = value } || ENV.delete("APP_URL")
    saved[1].try { |value| ENV["RENDER_EXTERNAL_URL"] = value } || ENV.delete("RENDER_EXTERNAL_URL")
  end
end

describe Vintage::Address do
  it "is APP_URL, without a trailing slash" do
    with_addresses("https://vintage.example.com/", "https://vintage.onrender.com") do
      Vintage::Address.base.should eq "https://vintage.example.com"
      Vintage::Address.mcp.should eq "https://vintage.example.com/mcp"
    end
  end

  it "is the address Render gave the service where APP_URL is unset or empty" do
    with_addresses(nil, "https://vintage.onrender.com") do
      Vintage::Address.base.should eq "https://vintage.onrender.com"
      Vintage::GitHub::Manifest.app_url.should eq "https://vintage.onrender.com"
      Vintage::SocialAuth.callback_url("github").should eq "https://vintage.onrender.com/auth/github/callback"
    end
    with_addresses("", "https://vintage.onrender.com") { Vintage::Address.base.should eq "https://vintage.onrender.com" }
  end

  it "is this computer where neither is set" do
    with_addresses(nil, nil) { Vintage::Address.base.should eq "http://localhost:4000" }
  end
end
