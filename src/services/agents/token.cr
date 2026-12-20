module Vintage
  module Agents
    # An agent's credential: `Azu::Auth::AgentToken` behind Vintage's prefix (32 random bytes after `vtg_`). Vintage
    # keeps only its SHA-256 digest, which is enough to find the agent and useless for calling in.
    module Token
      PREFIX = "vtg_"

      def self.generate : String
        Azu::Auth::AgentToken.generate(PREFIX)
      end

      def self.digest(token : String) : String
        Azu::Auth::AgentToken.digest(token)
      end

      def self.hint(token : String) : String
        Azu::Auth::AgentToken.hint(token)
      end

      # Whether `text` can be a token at all; saves a database lookup for anything else.
      def self.shaped?(text : String) : Bool
        Azu::Auth::AgentToken.shaped?(text, PREFIX)
      end
    end
  end
end
