require "../spec_helper"
require "../support/web"

describe "the application shell" do
  it "sends a visitor from / to the sign-in page" do
    response = Web.html "/"
    response.status_code.should eq 303
    response.location.should eq "/login"
  end

  it "renders the sign-in page with the GitHub button and the hand-written stylesheet" do
    body = Web.html("/login").body
    body.should contain %(href="/auth/github")
    body.should contain %(href="/assets/vintage.css")
    body.should contain "Continue with GitHub"
    body.should_not contain "daisyUI"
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
     "/assets/fonts/jetbrains-mono.woff2", "/assets/favicon.svg"}.each do |path|
      c.get(path).status_code.should eq(200), "expected #{path} to be served"
    end
  end

  it "never serves the template sources" do
    Web.client.get("/templates/app_layout.jinja").status_code.should eq 404
  end
end
