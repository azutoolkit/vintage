require "../spec_helper"
require "../support/web"

describe "the application shell" do
  it "sends a visitor from / to the sign-in page" do
    response = Web.html "/"
    response.status_code.should eq 303
    response.location.should eq "/login"
  end

  it "renders the sign-in page with the GitHub button and the hand-written stylesheet" do
    Fixtures.app
    body = Web.html("/login").body
    body.should contain %(href="/auth/github")
    body.should contain %(href="/assets/vintage.css")
    body.should contain "Continue with GitHub"
    body.should_not contain "daisyUI"
  end

  it "points at setup instead while no GitHub App exists" do
    body = Web.html("/login").body
    body.should contain %(href="/setup")
    body.should_not contain %(href="/auth/github")
  end

  it "offers local accounts outside production" do
    Vintage.local_accounts?.should be_true
    body = Web.html("/login").body
    body.should contain %(action="/login")
    Web.html("/register").status_code.should eq 200
  end

  it "serves the stylesheet, the scripts and the fonts" do
    c = Web.client
    {"/assets/vintage.css", "/assets/vintage.js", "/assets/theme.js", "/assets/fonts/inter.woff2",
     "/assets/fonts/jetbrains-mono.woff2", "/assets/favicon.svg", "/favicon.ico", "/assets/apple-touch-icon.png",
     "/assets/logo/vintage-mark.svg"}.each do |path|
      c.get(path).status_code.should eq(200), "expected #{path} to be served"
    end
  end

  it "shows a GitHub account on the account page, and says what a local account lacks" do
    Web.get(Web.signed_in_as(Fixtures.user("mchen")), "/account").body.should contain "@mchen"
    Web.get(Web.signed_in_as(Fixtures.local_user), "/account").body.should contain "local account for development"
  end

  it "never serves the template sources" do
    Web.client.get("/templates/app_layout.jinja").status_code.should eq 303
    Web.signed_in_as(Fixtures.local_user).get("/templates/app_layout.jinja").status_code.should eq 404
  end
end
