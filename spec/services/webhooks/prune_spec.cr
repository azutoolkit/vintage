require "../../spec_helper"

private def delivery(id : String, state : String) : Nil
  stored = WebhookDelivery.new(id, "push", "{}")
  stored.state = state
  stored.save!
end

private def kept : Array(String)
  WebhookDelivery.order(id: :asc).all.map(&.delivery_id)
end

describe "Vintage::Webhooks.prune" do
  it "removes handled deliveries after a week, and keeps those that wait or failed" do
    delivery "processed", WebhookDelivery::PROCESSED
    delivery "ignored", WebhookDelivery::IGNORED
    delivery "received", WebhookDelivery::RECEIVED
    delivery "failed", WebhookDelivery::FAILED

    Vintage::Webhooks.prune(Time.utc + 6.days)
    kept.should eq %w[processed ignored received failed]

    Vintage::Webhooks.prune(Time.utc + 8.days)
    kept.should eq %w[received failed]
  end
end
