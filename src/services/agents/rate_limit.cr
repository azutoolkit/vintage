module Vintage
  module Agents
    # How often an agent may call, and how often an address may present a token that is not one. Counted in
    # the store `THROTTLE_STORE` names (`redis` to count across web processes, memory otherwise).
    module RateLimit
      # Calls per minute for one agent (`AGENT_RATE_LIMIT`); a long wait for work is one call.
      CALLS = Azu::Handler::Throttle::Limits.new(60, 30, AuthThrottle.setting("AGENT_RATE_LIMIT", 300))
      # Wrong tokens per minute from one address, then a minute of silence.
      FAILURES = Azu::Handler::Throttle::Limits.new(60, 60, 20)

      class_getter store : Azu::Handler::Throttle::Store { Azu::Handler::Throttle::Store.from_env }

      # Forgets every count. For the specs. The store is the one `AgentGate` counts in, so it is emptied, not replaced.
      def self.reset : Nil
        store.reset
      end

      # Seconds to wait when the agent is over its limit, nil when the call may go on.
      def self.call(agent : Agent) : Int32?
        store.hit("agent:#{agent.id}", CALLS).retry_after
      end

      def self.failure(address : String) : Int32?
        store.hit("agent-auth:#{address}", FAILURES).retry_after
      end
    end
  end
end
