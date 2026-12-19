require "openssl/hmac"
require "crypto/subtle"

module Vintage
  module GitHub
    # Checks that a webhook body was signed by GitHub with the app's webhook secret (`X-Hub-Signature-256`).
    module Webhook
      PREFIX = "sha256="

      def self.signature(secret : String, body : String | Bytes) : String
        PREFIX + OpenSSL::HMAC.hexdigest(:sha256, secret, body)
      end

      # Constant-time: a wrong signature takes as long to refuse as a nearly right one.
      def self.verified?(secret : String, body : String | Bytes, header : String?) : Bool
        return false if secret.empty? || header.nil? || !header.starts_with?(PREFIX)
        Crypto::Subtle.constant_time_compare(signature(secret, body), header)
      end
    end
  end
end
