require "azu/joobq"

module Vintage
  # Acts on one stored GitHub delivery.
  struct ProcessWebhookJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "webhooks"
    @retries = 5
    @max_retries = 5

    getter delivery_id : Int64

    def initialize(@delivery_id : Int64)
    end

    def perform
      WebhookDelivery.find?(delivery_id).try { |delivery| Webhooks::Process.new.run(delivery) }
    end
  end
end
