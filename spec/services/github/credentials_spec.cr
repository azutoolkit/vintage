require "../../spec_helper"

describe Vintage::GitHub::Credentials do
  it "has none until the app is created" do
    Vintage::GitHub::Credentials.current.should be_nil
    Vintage::GitHub::Credentials.configured?.should be_false
    expect_raises(Vintage::GitHub::Error, "not set up") { Vintage::GitHub::Credentials.current! }
  end

  it "stores what GitHub hands over, the secrets sealed, and reads it back" do
    credentials = Vintage::GitHub::Credentials.store(Fixtures.registration("vintage-for-acme", "hook-secret"))

    credentials.app_id.should eq "4242"
    credentials.slug.should eq "vintage-for-acme"
    credentials.webhook_secret.should eq "hook-secret"
    credentials.private_key.should contain "BEGIN RSA PRIVATE KEY"
    credentials.identity.id.should eq "4242"

    Setting.find_by!(key: "github.slug").sealed.should be_false
    %w[github.client_secret github.webhook_secret github.private_key].each do |key|
      row = Setting.find_by!(key: key)
      row.sealed.should be_true
      row.value.should_not contain "secret"
      row.value.should_not contain "PRIVATE KEY"
    end
  end

  it "is not configured while a field is missing" do
    Fixtures.app
    Setting.where(key: "github.private_key").delete_all
    Vintage::GitHub::Credentials.reset

    Vintage::GitHub::Credentials.configured?.should be_false
  end

  # An app created for an address GitHub cannot reach has no webhook, and GitHub hands over no secret for it.
  it "is configured without a webhook secret, and then takes no webhook" do
    credentials = Vintage::GitHub::Credentials.store(Fixtures.registration("vintage-for-acme", ""))

    credentials.webhook_secret.should eq ""
    Vintage::GitHub::Credentials.configured?.should be_true
    Vintage::GitHub::Credentials.current!.identity.id.should eq "4242"

    body = %({"action":"opened"})
    forged = Vintage::GitHub::Webhook.signature("", body)
    Vintage::Webhooks::Receive.call(body, forged, "delivery-1", "pull_request").should eq Vintage::Webhooks::Receive::Outcome::BadSignature
    WebhookDelivery.count.should eq 0
  end
end
