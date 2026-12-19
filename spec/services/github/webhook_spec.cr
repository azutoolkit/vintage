require "../../spec_helper"

describe Vintage::GitHub::Webhook do
  # The example from GitHub's "Validating webhook deliveries" documentation.
  it "computes GitHub's documented signature" do
    Vintage::GitHub::Webhook.signature("It's a Secret to Everybody", "Hello, World!")
      .should eq "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
  end

  it "accepts the right signature and refuses anything else" do
    body = %({"action":"created"})
    good = Vintage::GitHub::Webhook.signature("whsec", body)
    Vintage::GitHub::Webhook.verified?("whsec", body, good).should be_true
    Vintage::GitHub::Webhook.verified?("whsec", body + " ", good).should be_false
    Vintage::GitHub::Webhook.verified?("other", body, good).should be_false
    Vintage::GitHub::Webhook.verified?("whsec", body, nil).should be_false
    Vintage::GitHub::Webhook.verified?("whsec", body, good.sub("sha256=", "sha1=")).should be_false
    Vintage::GitHub::Webhook.verified?("", body, Vintage::GitHub::Webhook.signature("", body)).should be_false
  end
end
