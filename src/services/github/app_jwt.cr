require "jwt"

module Vintage
  module GitHub
    # The short-lived token a GitHub App signs with its private key to speak as itself (to list its installations
    # and to ask for installation tokens). GitHub refuses one that lives longer than ten minutes.
    module AppJwt
      LIFETIME = 9.minutes
      # Issued a minute in the past: GitHub refuses a token "from the future" when clocks differ.
      BACKDATE = 60.seconds

      def self.token(app_id : String, private_key : String, now : Time = Time.utc) : String
        payload = {"iat" => (now - BACKDATE).to_unix, "exp" => (now + LIFETIME).to_unix, "iss" => app_id}
        JWT.encode(payload, private_key, JWT::Algorithm::RS256)
      end
    end
  end
end
