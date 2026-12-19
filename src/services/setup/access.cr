require "crypto/subtle"

module Vintage
  module Setup
    # Who may create the GitHub App. The setup page is reachable before anyone can sign in, so in production it
    # asks for a code the operator chose (`VINTAGE_SETUP_CODE`); without one, setup stays closed.
    module Access
      CODE = "VINTAGE_SETUP_CODE"

      def self.code_required? : Bool
        Azu::CONFIG.strict_environment?
      end

      # Whether the form can be used at all.
      def self.open?(required : Bool = code_required?, expected : String? = code) : Bool
        !required || !expected.nil?
      end

      def self.allowed?(given : String, required : Bool = code_required?, expected : String? = code) : Bool
        return true unless required
        return false unless expected
        Crypto::Subtle.constant_time_compare(expected, given)
      end

      def self.code : String?
        Azu::Env.fetch?(CODE)
      end
    end
  end
end
