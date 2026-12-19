require "../spec_helper"
require "openssl/hmac"

private def post_webhook(body : String, event : String = "installation", delivery : String = "d-1", secret : String = "hook-secret")
  Web.client.post "/webhooks/github", body: body, headers: {
    "Content-Type"        => "application/json",
    "X-GitHub-Event"      => event,
    "X-GitHub-Delivery"   => delivery,
    "X-Hub-Signature-256" => "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, secret, body)}",
  }
end

describe "POST /webhooks/github" do
  it "accepts a signed delivery without a session or a CSRF token, and acts on it" do
    Fixtures.app
    github = Vintage::GitHub.api.as(FakeGitHub)
    acme = github.install("acme", 77_i64)
    github.repository(acme, "platform")

    response = post_webhook({action: "created", installation: {id: 77}}.to_json)

    response.status_code.should eq 202
    Organization.find_by!(installation_id: 77_i64).login.should eq "acme"
  end

  it "answers 200 to a replay and does the work once" do
    Fixtures.app
    Vintage::GitHub.api.as(FakeGitHub).install("acme", 77_i64)
    body = {action: "created", installation: {id: 77}}.to_json

    post_webhook(body).status_code.should eq 202
    post_webhook(body).status_code.should eq 200
    WebhookDelivery.count.should eq 1
  end

  it "answers 401 to a body signed with another secret" do
    Fixtures.app
    post_webhook({action: "created", installation: {id: 77}}.to_json, secret: "guess").status_code.should eq 401
    WebhookDelivery.count.should eq 0
  end

  it "answers 503 until the app exists and 400 to a body that is not JSON" do
    post_webhook("{}").status_code.should eq 503
    Fixtures.app
    post_webhook("not json").status_code.should eq 400
  end

  it "refuses a body larger than a delivery can be" do
    Fixtures.app
    body = %({"pad":"#{"x" * Vintage::Webhooks::Receive::MAX_BYTES}"})
    post_webhook(body).status_code.should eq 413
    WebhookDelivery.count.should eq 0
  end
end
