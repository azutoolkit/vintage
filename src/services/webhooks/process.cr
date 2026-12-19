module Vintage
  module Webhooks
    # What a stored delivery means for Vintage. Anything that changes who or what an installation covers
    # triggers a fresh sync from GitHub: the payload says that something changed, GitHub says what is true now.
    class Process
      RESYNC = %w[installation_repositories repository member membership organization team]

      def initialize(@api : GitHub::Api = GitHub.api)
      end

      def run(delivery : WebhookDelivery) : Nil
        return unless delivery.state == WebhookDelivery::RECEIVED || delivery.state == WebhookDelivery::FAILED
        state = handle(delivery)
        finish(delivery, state)
      rescue ex
        finish(delivery, WebhookDelivery::FAILED, ex.message)
        raise ex # the job retries; the delivery stays visible as failed meanwhile
      end

      private def handle(delivery : WebhookDelivery) : String
        installation_id = delivery.installation_id
        case delivery.event
        when "installation"
          return WebhookDelivery::IGNORED unless installation_id
          installation(installation_id, delivery.action)
        when .in?(RESYNC)
          return WebhookDelivery::IGNORED unless installation_id
          Organizations::Sync.new(@api).run(installation_id)
          WebhookDelivery::PROCESSED
        when "ping"
          WebhookDelivery::PROCESSED
        else
          WebhookDelivery::IGNORED
        end
      end

      private def installation(installation_id : Int64, action : String?) : String
        case action
        when "deleted"
          mark(installation_id, Organization::REMOVED)
        when "suspend"
          mark(installation_id, Organization::SUSPENDED)
        else
          Organizations::Sync.new(@api).run(installation_id)
        end
        WebhookDelivery::PROCESSED
      end

      private def mark(installation_id : Int64, state : String) : Nil
        Organization.where(installation_id: installation_id).update_all(state: state, updated_at: Time.utc)
      end

      private def finish(delivery : WebhookDelivery, state : String, error : String? = nil) : Nil
        delivery.state = state
        delivery.error = error.try(&.[0, 500])
        delivery.processed_at = Time.utc
        delivery.save!
      end
    end
  end
end
