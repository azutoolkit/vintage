require "digest/sha256"

module Vintage
  module Agents
    # An agent's credential: 32 random bytes behind a recognisable prefix. Vintage keeps only its SHA-256
    # digest, which is enough to find the agent and useless for calling in. A token of this length cannot be
    # guessed, so a plain digest (no salt, no slow hash) is the right tool.
    module Token
      PREFIX = "vtg_"
      SHAPE  = /\Avtg_[A-Za-z0-9_-]{43}\z/

      def self.generate : String
        PREFIX + Random::Secure.urlsafe_base64(32, padding: false)
      end

      def self.digest(token : String) : String
        Digest::SHA256.hexdigest(token)
      end

      def self.hint(token : String) : String
        token[-4..]
      end

      # Whether `text` can be a token at all; saves a database lookup for anything else.
      def self.shaped?(text : String) : Bool
        text.matches?(SHAPE)
      end
    end
  end
end
