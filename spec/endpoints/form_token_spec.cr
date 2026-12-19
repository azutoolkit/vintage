require "../spec_helper"

private def token(body : String) : String
  body.match(/name="_csrf" value="([^"]+)"/).not_nil![1]
end

describe "the CSRF field of a page" do
  it "stays the same from page to page while the visitor's token is good, so a page that is already open keeps working" do
    user = Fixtures.user("mchen")
    Fixtures.organization("acme", members: [user], repositories: ["platform"])
    client = Web.signed_in_as(user)

    first = Web.get(client, "/acme/inbox")
    second = Web.get(client, "/acme/landing")
    token(second.body).should eq token(first.body)
  end

  it "is a new token when the one held is past half its life, or was not signed here" do
    visitor = Web.client
    first = token(Web.get(visitor, "/login").body)
    token(Web.get(visitor, "/login").body).should eq first

    real = Azu::Clock.source
    begin
      Azu::Clock.source = Azu::Clock::Fake.new(Time.utc + (Azu::Handler::CSRF.default.cookie_max_age // 2 + 60).seconds)
      token(Web.get(visitor, "/login").body).should_not eq first
    ensure
      Azu::Clock.source = real
    end

    stranger = Web.client
    forged = "#{"a" * 43}:#{Time.utc.to_unix}:#{"b" * 64}"
    page = stranger.get "/login", headers: Web::HTML.merge({"Cookie" => "#{Azu::Handler::CSRF.default.cookie_name}=#{forged}"})
    token(page.body).should_not eq forged
  end
end
