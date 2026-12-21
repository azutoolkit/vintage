module Vintage
  module Agents
    # What happens to work an agent picked up and then went silent on. Each claim is watched by a run
    # (`Agents::Watch`, run `agent-task` on azu/runs) that asks `check` once the agent has been quiet for `after`:
    # the first silence puts the work back in the queue, the second fails it and tells the agent's supervisor
    # (`Notify.agent_stuck`). This is the only place work is taken back for silence.
    #
    # A batch (`Tasks.batch`) is held, watched and taken back together: news on any of its tasks counts for all.
    module Quiet
      REASON = "went quiet"

      enum Outcome
        # The work is no longer held: finished, failed, withdrawn or already taken back. The watch ends.
        Over
        # The agent said something within `after`. The watch waits again.
        Again
        # Put back in the queue, to be claimed again. The watch ends; the next claim has its own.
        Released
        # Failed, and the supervisor told. The watch ends.
        Failed
      end

      # How long an agent may hold work without a word: `AGENT_TASK_QUIET_MINUTES`, 30 by default.
      def self.after : Time::Span
        Azu::Env.int("AGENT_TASK_QUIET_MINUTES", 30).clamp(1, 7 * 24 * 60).minutes
      end

      def self.check(task_id : Int64, now : Time = Azu::Clock.now, quiet : Time::Span = after) : Outcome
        task = AgentTask.find?(task_id)
        return Outcome::Over unless task && task.state == AgentTask::CLAIMED
        held = Tasks.batch(task)
        held = [task] if held.empty?
        last = held.compact_map { |one| one.updated_at || one.claimed_at }.max?
        return Outcome::Again if last && now - last < quiet

        if (task.releases || 0).zero?
          release(held)
          Outcome::Released
        else
          held.each_with_index { |one, index| Tasks.fail(one, REASON, notify: index.zero?) }
          Outcome::Failed
        end
      end

      private def self.release(held : Array(AgentTask)) : Nil
        held.each do |one|
          one.state = AgentTask::QUEUED
          one.claimed_at = nil
          one.progress = nil
          one.releases = (one.releases || 0) + 1
          one.save!
        end
        lead = held.first
        Live.work(lead.agent_id)
        Review.find?(lead.review_id).try { |review| Live.review(review, "task") }
      end
    end
  end
end
