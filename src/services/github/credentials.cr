module Vintage
  module GitHub
    # The GitHub App this instance runs as. The environment wins when it names the whole app (a deployment
    # that manages its own secrets); otherwise the values the setup page stored, sealed, in the database.
    record Credentials, app_id : String, slug : String, client_id : String, client_secret : String,
      webhook_secret : String, private_key : String do
      ENV_NAMES = {
        app_id: "GITHUB_APP_ID", slug: "GITHUB_APP_SLUG", client_id: "GITHUB_CLIENT_ID",
        client_secret: "GITHUB_CLIENT_SECRET", webhook_secret: "GITHUB_WEBHOOK_SECRET", private_key: "GITHUB_PRIVATE_KEY",
      }
      SECRET_FIELDS = {:client_secret, :webhook_secret, :private_key}
      # An app created for an address GitHub cannot reach has no webhook, so no secret for one. Without it
      # every delivery is refused (`Webhook.verified?`).
      OPTIONAL_FIELDS = {:webhook_secret}
      # Another process learns of a finished setup within this time.
      CACHE_FOR = 30.seconds

      @@cached : Credentials? = nil
      @@cached_at : Time::Instant? = nil
      @@lock = Mutex.new

      def self.current : Credentials?
        @@lock.synchronize do
          at = @@cached_at
          if at.nil? || Time.instant - at > CACHE_FOR
            @@cached = from_env || from_settings
            @@cached_at = Time.instant
          end
          @@cached
        end
      end

      def self.current! : Credentials
        current || raise Error.new(503, "The GitHub App is not set up yet")
      end

      def self.configured? : Bool
        !current.nil?
      end

      def self.store(app : AppRegistration) : Credentials
        values = {
          app_id: app.id.to_s, slug: app.slug, client_id: app.client_id, client_secret: app.client_secret,
          webhook_secret: app.webhook_secret, private_key: app.pem,
        }
        VintageDB.transaction do
          values.each { |field, value| Settings.set(key(field), value, secret: SECRET_FIELDS.includes?(field)) }
        end
        reset
        current!
      end

      def self.reset : Nil
        @@lock.synchronize { @@cached_at = nil }
      end

      def identity : AppIdentity
        AppIdentity.new(app_id, private_key)
      end

      private def self.key(field : Symbol) : String
        "github.#{field}"
      end

      private def self.from_env : Credentials?
        build { |field| ENV[ENV_NAMES[field]]?.presence }
      end

      private def self.from_settings : Credentials?
        build { |field| Settings.get(key(field)).presence }
      end

      private def self.build(& : Symbol -> String?) : Credentials?
        values = {} of Symbol => String
        ENV_NAMES.each_key do |field|
          value = yield field
          return if value.nil? && !OPTIONAL_FIELDS.includes?(field)
          values[field] = value || ""
        end
        # A private key handed over in one environment line carries literal \n.
        new(values[:app_id], values[:slug], values[:client_id], values[:client_secret], values[:webhook_secret],
          values[:private_key].gsub("\\n", "\n"))
      end
    end
  end
end
