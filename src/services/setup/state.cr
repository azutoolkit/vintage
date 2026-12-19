require "crypto/subtle"

module Vintage
  module Setup
    # The `state` of the app-manifest flow. GitHub sends the browser back with it, and only a browser that passed
    # the setup form holds one: the value is sealed by this server (so it cannot be made up) and also kept in a
    # cookie (so it cannot be replayed from another browser). The session cookie is SameSite=Strict and is not
    # sent on the way back from GitHub, hence a cookie of its own.
    module State
      COOKIE  = "vintage_setup"
      TTL     = 1.hour
      BINDING = "setup-state"

      def self.issue : String
        Secrets.seal((Time.utc + TTL).to_unix.to_s, BINDING)
      end

      def self.valid?(given : String?, cookie : String?) : Bool
        return false unless given && cookie && !given.empty?
        return false unless Crypto::Subtle.constant_time_compare(given, cookie)
        expires = Secrets.open(given, BINDING).to_i64?
        !expires.nil? && Time.utc.to_unix < expires
      rescue Secrets::Error
        false
      end

      def self.cookie(value : String, max_age : Time::Span = TTL) : HTTP::Cookie
        HTTP::Cookie.new(COOKIE, value, path: "/setup", max_age: max_age, http_only: true,
          secure: GitHub::Manifest.app_url.starts_with?("https://"), samesite: HTTP::Cookie::SameSite::Lax)
      end

      def self.clear : HTTP::Cookie
        cookie("", 0.seconds)
      end
    end
  end
end
