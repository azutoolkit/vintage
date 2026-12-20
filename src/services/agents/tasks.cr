module Vintage
  module Agents
    # Work handed to the agent that wrote a review: "change this" in a thread. The agent picks a task up,
    # says what it is doing, and answers with a new revision or with why it could not.
    #
    # An agent gets `MAX_ROUNDS` instructions per thread. After that the thread is a person's to finish: an
    # agent that has not got it right in three tries is not helped by a fourth.
    module Tasks
      MAX_ROUNDS   =   3
      PROGRESS_MAX = 300

      # Why `review`'s agent cannot be instructed (in `thread`, when given); nil when it can.
      def self.refusal(review : Review, thread : ReviewThread?, can_write : Bool) : String?
        return "Only a review opened by an agent can be handed back to one." unless review.by_agent? && review.agent_id
        return "#{review.label} is #{review.status}, so there is nothing left to change." unless review.open?
        return "Instructing #{review.author_name} needs write access to the repository on GitHub." unless can_write
        return nil unless thread
        id = thread.id.not_nil!
        if AgentTask.where(thread_id: id, state: [AgentTask::QUEUED, AgentTask::CLAIMED]).exists?
          return "#{review.author_name} has not answered the last instruction in this thread yet."
        end
        if rounds(id) >= MAX_ROUNDS
          return "#{review.author_name} has had #{MAX_ROUNDS} attempts in this thread. A person takes it from here."
        end
        nil
      end

      def self.rounds(thread_id : Int64) : Int32
        AgentTask.where(thread_id: thread_id).count.to_i
      end

      # Queues the instruction in `comment` for the review's agent. Call `refusal` first.
      def self.request(review : Review, thread : ReviewThread, comment : Comment) : AgentTask
        agent = review.agent_id || raise Threads::Refused.new("#{review.label} was not opened by an agent")
        task = AgentTask.new(review.organization_id, review.id.not_nil!, agent, comment.body)
        task.thread_id = thread.id
        task.comment_id = comment.id
        task.round = rounds(thread.id.not_nil!) + 1
        task.save!
        task
      end

      # Hands a review back to the agent that wrote it: it did not land (it conflicts with the default branch, or
      # failed its checks there), or its proof failed. nil when there is no agent to ask, one is already on it,
      # or it has had its tries. A proof's tries are counted apart from a landing's.
      def self.repair(review : Review, kind : String, instruction : String) : AgentTask?
        agent_id = review.agent_id
        return unless review.by_agent? && agent_id && review.open?
        return unless Agent.find?(agent_id).try(&.active?)
        family = kind == AgentTask::PROOF ? [AgentTask::PROOF] : AgentTask::LANDING_REPAIRS
        earlier = AgentTask.where(review_id: review.id.not_nil!, kind: family).all
        return if earlier.any?(&.live?) || earlier.size >= MAX_ROUNDS

        task = AgentTask.new(review.organization_id, review.id.not_nil!, agent_id, instruction)
        task.kind = kind
        task.round = earlier.size + 1
        task.save!
        Live.work(agent_id)
        tell(task)
        task
      end

      # Hands the agent its oldest waiting task, marked as picked up. Two calls never get the same task.
      def self.claim(agent_id : Int64) : AgentTask?
        id = VintageDB.exec_query do |connection|
          connection.query_one?(<<-SQL, AgentTask::CLAIMED, agent_id, AgentTask::QUEUED, as: Int64)
            UPDATE agent_tasks SET state = $1, claimed_at = now(), updated_at = now()
            WHERE id = (SELECT id FROM agent_tasks WHERE agent_id = $2 AND state = $3
                        ORDER BY id LIMIT 1 FOR UPDATE SKIP LOCKED)
            RETURNING id
            SQL
        end
        task = id.try { |found| AgentTask.find?(found) }
        task.try { |found| tell(found) }
        task
      end

      # A status line from the agent, shown in the thread while it works.
      def self.progress(task : AgentTask, line : String) : Nil
        return unless task.state == AgentTask::CLAIMED
        task.progress = line.gsub(/\s+/, " ").strip[0, PROGRESS_MAX]
        task.save!
        tell(task)
      end

      # The agent answered, usually with a new revision.
      def self.finish(task : AgentTask, revision : Revision? = nil) : Nil
        return unless task.live?
        task.state = AgentTask::DONE
        task.result_revision_id = revision.try(&.id)
        task.finished_at = Time.utc
        task.save!
        tell(task)
      end

      def self.fail(task : AgentTask, reason : String) : Nil
        return unless task.live?
        task.state = AgentTask::FAILED
        task.failure = reason.gsub(/\s+/, " ").strip[0, PROGRESS_MAX]
        task.finished_at = Time.utc
        task.save!
        tell(task)
        Review.find?(task.review_id).try { |review| Notify.agent_stuck(review, task) }
      end

      private def self.tell(task : AgentTask) : Nil
        Review.find?(task.review_id).try { |review| Live.review(review, "task") }
      end
    end
  end
end
