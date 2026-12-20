module Vintage
  module Agents
    # An agent as the caller of a request: set by `AgentGate` once the bearer token checked out. It is an
    # `Azu::Auth::Agent` (so `agent?` is true, `humans_only!` refuses it and audit events name it), supervised by
    # the owner who made it, and carries the agent's record.
    class Principal < Azu::Auth::Agent
      getter agent : Agent

      def initialize(@agent : Agent)
        super("agent:#{@agent.id}", @agent.name, supervisor: @agent.supervisor_login, client: @agent.client)
      end
    end
  end
end
