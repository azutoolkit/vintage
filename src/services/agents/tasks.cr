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

      # The instruction on `review` the agent has not answered that says exactly `text`, if any. Sending the same
      # words again would only queue the same work twice.
      def self.repeat(review : Review, text : String) : AgentTask?
        said = Threads::Open.clean(text)
        unanswered(review).find { |task| task.instruction == said }
      rescue Threads::Refused
        nil
      end

      def self.repeated(review : Review, task : AgentTask) : String
        "#{review.author_name} already has this instruction and has not answered it yet#{task.thread_id.try { |id| " (thread #{id})" }}."
      end

      # Where the agent stands with work it has been sent and not picked up: connected, offline, never seen,
      # or revoked. The thread and the notice after sending say the same sentence.
      def self.waiting(review : Review) : String
        name = review.author_name
        agent = review.agent_id.try { |id| Agent.find?(id) }
        return "Waiting for #{name} to pick this up." unless agent
        return "#{name} cannot pick this up: its token was revoked. An owner gives it a new one under Settings, Agents." unless agent.active?
        return "#{name} has not connected yet. #{ASKS}" unless agent.last_seen_at
        agent.online? ? "Waiting for #{name} to pick this up." : "#{name} is offline. #{ASKS}"
      end

      ASKS = "It picks this up when it connects: an agent gets its work when it calls vintage_wait_for_work."

      def self.rounds(thread_id : Int64) : Int32
        AgentTask.where(thread_id: thread_id).count.to_i
      end

      # Queues the instruction in `comment` for the review's agent. Call `refusal` first.
      def self.request(review : Review, thread : ReviewThread, comment : Comment, batch : ReviewBatch? = nil) : AgentTask
        agent = review.agent_id || raise Threads::Refused.new("#{review.label} was not opened by an agent")
        task = AgentTask.new(review.organization_id, review.id.not_nil!, agent, comment.body)
        task.thread_id = thread.id
        task.comment_id = comment.id
        task.batch_id = batch.try(&.id)
        task.requested_by = comment.author_name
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

      # Hands the agent its oldest waiting task, marked as picked up, with every other task of the batch it came
      # in (`batch`). Two calls never get the same task.
      def self.claim(agent_id : Int64) : AgentTask?
        id = VintageDB.exec_query do |connection|
          connection.query_one?(<<-SQL, AgentTask::CLAIMED, agent_id, AgentTask::QUEUED, as: Int64)
            WITH first AS (
              SELECT id, batch_id FROM agent_tasks WHERE agent_id = $2 AND state = $3
              ORDER BY id LIMIT 1 FOR UPDATE SKIP LOCKED
            ), taken AS (
              UPDATE agent_tasks SET state = $1, claimed_at = now(), updated_at = now()
              WHERE state = $3 AND agent_id = $2
                AND (id = (SELECT id FROM first) OR batch_id = (SELECT batch_id FROM first))
              RETURNING id
            )
            SELECT min(id) FROM taken HAVING count(*) > 0
            SQL
        end
        task = id.try { |found| AgentTask.find?(found) }
        task.try do |found|
          tell(found)
          Background.watch_task(found)
        end
        task
      end

      # The tasks an agent holds together: those of `task`'s batch it has picked up, in order. Just `task`
      # when it came alone.
      def self.batch(task : AgentTask) : Array(AgentTask)
        id = task.batch_id || return [task]
        AgentTask.where(batch_id: id, agent_id: task.agent_id, state: AgentTask::CLAIMED).order(id: :asc).all
      end

      # A status line from the agent, shown in the thread while it works: in every thread of a batch.
      def self.progress(task : AgentTask, line : String) : Nil
        return unless task.state == AgentTask::CLAIMED
        text = line.gsub(/\s+/, " ").strip[0, PROGRESS_MAX]
        batch(task).each do |held|
          held.progress = text
          held.save!
        end
        tell(task)
      end

      # A person takes back work the agent has not finished. An agent that had picked it up is not handed it
      # again, and learns it on its next call.
      def self.withdraw(task : AgentTask, by : String) : Nil
        return unless task.live?
        task.state = AgentTask::FAILED
        task.failure = "Withdrawn by @#{by}."
        task.finished_at = Time.utc
        task.save!
        Live.work(task.agent_id)
        tell(task)
      end

      # The instructions the review's agent has not answered, oldest first.
      def self.unanswered(review : Review) : Array(AgentTask)
        AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::INSTRUCTION, state: [AgentTask::QUEUED, AgentTask::CLAIMED])
          .order(id: :asc).all
      end

      # A person takes back every instruction the review's agent has not answered. Returns how many there were.
      def self.recall(review : Review, by : String) : Int32
        tasks = unanswered(review)
        tasks.each { |task| withdraw(task, by) }
        tasks.size
      end

      # The review ended (closed or landed), so it takes no more revisions: every agent's unfinished work on it is
      # taken back, reviews that were asked for included. Opening the review again does not hand it out again.
      def self.retire(review : Review, by : String) : Nil
        AgentTask.where(review_id: review.id.not_nil!, state: [AgentTask::QUEUED, AgentTask::CLAIMED]).order(id: :asc).all
          .each { |task| withdraw(task, by) }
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

      # The agent could not do it (or went quiet twice, `Quiet`). The supervisor is told once: `notify: false` for
      # the other tasks of a batch that failed together.
      def self.fail(task : AgentTask, reason : String, notify : Bool = true) : Nil
        return unless task.live?
        task.state = AgentTask::FAILED
        task.failure = reason.gsub(/\s+/, " ").strip[0, PROGRESS_MAX]
        task.finished_at = Time.utc
        task.save!
        tell(task)
        return unless notify
        Review.find?(task.review_id).try { |review| Notify.agent_stuck(review, task) }
      end

      private def self.tell(task : AgentTask) : Nil
        Review.find?(task.review_id).try { |review| Live.review(review, "task") }
      end
    end
  end
end
