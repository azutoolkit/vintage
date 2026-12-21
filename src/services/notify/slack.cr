require "http/client"

module Vintage
  module Notify
    # An organization's Slack channel: one incoming-webhook address, kept sealed. Whoever holds the address
    # can post to the channel, so it is a secret: it is never shown again, logged or put in an error.
    module Slack
      HOST    = "hooks.slack.com"
      TIMEOUT = 10.seconds

      # The post did not go through. The message never contains the address.
      class Failed < Exception
      end

      # Sends `body` (JSON) to `address` and answers the status code. The specs put a recorder here.
      class_property transport : Proc(String, String, Int32) = ->(address : String, body : String) { Slack.send(address, body) }

      # Only an incoming webhook of Slack itself: an address typed here must not make Vintage call some
      # other host.
      def self.valid?(address : String) : Bool
        uri = URI.parse(address)
        uri.scheme == "https" && uri.host == HOST && uri.port.in?(nil, 443) && uri.user.nil? &&
          uri.query.nil? && uri.fragment.nil? && uri.path.matches?(%r{\A/services/[A-Za-z0-9/_-]+\z})
      rescue URI::Error
        false
      end

      def self.set?(organization_id : Int64) : Bool
        Setting.where(key: key(organization_id)).exists?
      end

      def self.set(organization : Organization, address : String) : Nil
        raise Failed.new("That is not an incoming-webhook address of Slack.") unless valid?(address)
        Settings.set(key(organization.id.not_nil!), address, secret: true)
        Settings.delete(error_key(organization.id.not_nil!))
      end

      def self.remove(organization : Organization) : Nil
        Settings.delete(key(organization.id.not_nil!))
        Settings.delete(error_key(organization.id.not_nil!))
      end

      # Why the last post did not go through, until one does.
      def self.last_error(organization : Organization) : String?
        Settings.get(error_key(organization.id.not_nil!))
      end

      # Posts the event stored as the channel's row `notification_id`. Raises `Failed` so a job tries again.
      def self.deliver(notification_id : Int64) : Nil
        return unless row = Notification.find?(notification_id)
        return unless row.github_user_id == Notification::CHANNEL
        post(row.organization_id, text(row))
      end

      def self.test(organization : Organization, by : String) : Nil
        post(organization.id.not_nil!, "#{escape(by)} connected this channel to Vintage for #{escape(organization.login)}. " \
                                       "Reviews that wait for approval, landings and failing default branches are posted here.")
      end

      # The line, and a link to what it is about. Slack reads `<`, `>` and `&` as markup, so a title cannot
      # ping a channel or forge a link.
      def self.text(row : Notification) : String
        organization = Organization.find?(row.organization_id)
        review = row.review_id.try { |id| Review.find?(id) }
        repository = row.repository_id.try { |id| Repository.find?(id) }
        return escape(row.line) unless organization
        # A channel is read by people Vintage cannot tell apart, so it gets what someone in no team may see.
        line = escape(Repositories::Visibility.nobody(organization).scrub(repository, row.line))
        if review
          "#{line}\n<#{Address.base}/#{organization.slug}/reviews/#{review.number}|Open #{review.label}>"
        elsif repository
          "#{line}\n<#{Address.base}/#{organization.slug}/landing/#{repository.name}|Open #{escape(repository.name)}>"
        else
          line
        end
      end

      def self.escape(text : String) : String
        text.gsub('&', "&amp;").gsub('<', "&lt;").gsub('>', "&gt;")
      end

      private def self.post(organization_id : Int64, text : String) : Nil
        address = Settings.get(key(organization_id)) || return
        code = transport.call(address, {text: text}.to_json)
        return Settings.delete(error_key(organization_id)) if 200 <= code < 300
        fail(organization_id, "Slack answered #{code}.#{code == 404 || code == 410 ? " The address may have been removed in Slack." : ""}")
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error
        fail(organization_id, "Slack could not be reached.")
      end

      private def self.fail(organization_id : Int64, reason : String) : NoReturn
        Settings.set(error_key(organization_id), "#{reason} (#{Time.utc.to_s("%Y-%m-%d %H:%M")} UTC)")
        raise Failed.new(reason)
      end

      protected def self.send(address : String, body : String) : Int32
        uri = URI.parse(address)
        client = HTTP::Client.new(uri)
        client.connect_timeout = TIMEOUT
        client.read_timeout = TIMEOUT
        client.post(uri.request_target, HTTP::Headers{"Content-Type" => "application/json", "User-Agent" => "vintage"}, body).status_code
      ensure
        client.try(&.close)
      end

      private def self.key(organization_id : Int64) : String
        "slack.webhook.#{organization_id}"
      end

      private def self.error_key(organization_id : Int64) : String
        "slack.error.#{organization_id}"
      end
    end
  end
end
