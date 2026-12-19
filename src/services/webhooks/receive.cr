require "json"

module Vintage
  module Webhooks
    # Takes one delivery from GitHub: checks its signature, stores it once and hands it to a worker.
    # The request is answered before any work happens, so GitHub never waits on Vintage.
    module Receive
      enum Outcome
        Accepted
        Duplicate
        BadSignature
        NotConfigured
        Malformed
      end

      # GitHub caps a payload at 25 MB; nothing Vintage listens to comes near this.
      MAX_BYTES = 5 * 1024 * 1024

      def self.call(body : String, signature : String?, delivery_id : String?, event : String?) : Outcome
        return Outcome::NotConfigured unless credentials = GitHub::Credentials.current
        return Outcome::BadSignature unless GitHub::Webhook.verified?(credentials.webhook_secret, body, signature)
        return Outcome::Malformed unless delivery_id && event && !delivery_id.empty? && !event.empty?
        return Outcome::Malformed unless payload = JSON.parse(body).as_h?

        return Outcome::Duplicate if WebhookDelivery.exists?(delivery_id: delivery_id)
        delivery = WebhookDelivery.new(delivery_id, event, body, payload["action"]?.try(&.as_s?),
          payload.dig?("installation", "id").try(&.as_i64?))
        delivery.save!
        Background.process_webhook(delivery.id.not_nil!)
        Outcome::Accepted
      rescue JSON::ParseException
        Outcome::Malformed
      rescue ex : DB::Error
        # Two deliveries with one id raced: the unique index kept the first.
        raise ex unless delivery_id && WebhookDelivery.exists?(delivery_id: delivery_id)
        Outcome::Duplicate
      end
    end
  end
end
