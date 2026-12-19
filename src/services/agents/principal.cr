module Vintage
  module Agents
    # An agent as the caller of a request: set by `AgentGate` once the bearer token checked out.
    class Principal < Azu::Auth::Principal
      getter agent : Agent

      def initialize(@agent : Agent)
      end

      def id : String
        "agent:#{agent.id}"
      end

      def name : String?
        agent.name
      end

      def auth_scheme : Symbol
        :bearer
      end
    end
  end
end
