module Vintage
  module Agents
    # An agent asking for its next piece of work, and waiting a while when there is none.
    module Waiting
      MAX = 50.seconds
      # A wake-up can be lost (a restart, Redis away for a moment), so a waiting call looks again by itself.
      LOOK = 5.seconds

      # The task the agent should work on, and whether it had it already. An agent that asks again while it
      # holds a task gets that task back: it lost the answer or its place, and one task at a time is the deal.
      def self.next(agent : Agent, wait : Time::Span) : {AgentTask, Bool}?
        id = agent.id.not_nil!
        held = AgentTask.where(agent_id: id, state: AgentTask::CLAIMED).order(id: :asc).first
        return {held, true} if held
        if task = Tasks.claim(id)
          return {task, false}
        end
        return if wait <= Time::Span.zero

        woken = ::Channel(Nil).new(1)
        subscription = Azu::PubSub.subscribe(Live.agent_topic(id)) do |_|
          select
          when woken.send(nil)
          else
          end
        end
        begin
          deadline = Time.instant + Math.min(wait, MAX)
          loop do
            if task = Tasks.claim(id)
              return {task, false}
            end
            left = deadline - Time.instant
            return if left <= Time::Span.zero
            select
            when woken.receive
            when timeout(Math.min(left, LOOK))
            end
          end
        ensure
          subscription.cancel
        end
      end
    end
  end
end
