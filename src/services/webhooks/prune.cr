module Vintage
  module Webhooks
    # How long a handled delivery is kept: longer than GitHub lets one be sent again (three days), because a stored
    # delivery is what tells `Receive` that it came before.
    KEPT = 7.days

    # Removes the deliveries that were handled or ignored more than `KEPT` ago: their payloads are most of what the
    # database holds. One that still waits, or that failed and says why, stays.
    def self.prune(now : Time = Time.utc) : Nil
      WebhookDelivery.where(state: [WebhookDelivery::PROCESSED, WebhookDelivery::IGNORED])
        .where { created_at < now - KEPT }.delete_all
    end
  end
end
