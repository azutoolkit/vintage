module Vintage
  module Agents
    # Agents reviewing each other's changes. A reviewer agent is handed a task of kind `review`, reads the diff
    # through its tools, opens threads and gives a verdict (`Operations#give_verdict`). This module alone decides
    # who may review a review, hands that work out and says whether an `approve` counts for the policy.
    #
    # An `approve` counts only where an organization rule says `agent_review`, and then only on that rule's
    # approvals from anyone, for an agent's change that is not of high risk (`counts?`). It never counts for a team,
    # a person's change or a repository rule. A reviewer is never the author, and the person who answers for it is
    # neither the author nor the person who answers for the author: otherwise a person could approve their own
    # change through an agent they supervise.
    module Reviewers
      # How many reviews a policy rule asks for on one review, across its revisions. After that a person asks.
      AUTO_MAX = 3
      # `requested_by` of a task a policy rule asked for.
      POLICY = "policy:"

      # Why `reviewer` may not review `review` now, or nil when it may.
      def self.refusal(review : Review, reviewer : Agent) : String?
        return "#{review.label} is #{review.status}, so there is nothing left to review." unless review.open?
        conflict(review, reviewer) || unseen(review, reviewer)
      end

      # Why `reviewer`'s verdict on `review` cannot be the review of someone independent, whatever the review's state.
      def self.conflict(review : Review, reviewer : Agent) : String?
        return "#{reviewer.name} is revoked." unless reviewer.active?
        return "#{reviewer.name} is not in this organization." unless reviewer.organization_id == review.organization_id
        return "#{reviewer.name} opened #{review.label}; another agent reviews it." if review.agent_id == reviewer.id
        repository = Repository.find?(review.repository_id)
        return "#{reviewer.name} was not given this repository." unless repository && Registry.may_use?(reviewer, repository)
        if author = review.agent_id.try { |id| Agent.find?(id) }
          if author.supervisor_github_id == reviewer.supervisor_github_id
            return "#{reviewer.name} and #{author.name} answer to the same person, @#{reviewer.supervisor_login}."
          end
        elsif author_person?(review, reviewer)
          return "#{reviewer.name} answers to @#{reviewer.supervisor_login}, who wrote #{review.label}."
        end
        nil
      end

      # Why `reviewer` cannot review `review` as it stands: some files of its latest revision are hidden from the
      # person who answers for it (`Repositories::Visibility`).
      def self.unseen(review : Review, reviewer : Agent) : String?
        repository = Repository.find?(review.repository_id) || return
        latest = Revision.where(review_id: review.id.not_nil!).order(number: :desc).first? || return
        return if Repositories::Visibility.for(reviewer).on(review).sees?(repository, latest)
        "Some files of #{review.label} are hidden from #{reviewer.name} by the organization's rules."
      end

      # Whether a reviewer agent's `approve` may count for `revision`'s policy at all: the review is an agent's and
      # the revision's risk is known and not high, and it does nothing beyond what its review says (`Intent`).
      # `Policy::Status` then counts it only on the line of the organization's rule with `agent_review`, up to its count.
      def self.counts?(review : Review, revision : Revision) : Bool
        return false unless review.by_agent? && review.agent_id
        risk = revision.risk || return false
        !Semantic::Risk.from(risk).high? && !Intent.beyond?(revision)
      end

      # The names of the reviewer agents whose `approve` on `revision` may be counted, by revision id: verdicts of
      # agents that `conflict` now refuses (revoked, given other repositories, supervised by the author) are dropped.
      def self.votes(reviews : Hash(Int64, Review), revisions : Array(Revision)) : Hash(Int64, Array(String))
        result = {} of Int64 => Array(String)
        return result if revisions.empty?
        verdicts = AgentVerdict.where(revision_id: revisions.map(&.id.not_nil!), verdict: AgentVerdict::APPROVE).order(id: :asc).all
        return result if verdicts.empty?
        agents = Agent.where(id: verdicts.map(&.agent_id).uniq).all.index_by(&.id.not_nil!)
        by_id = revisions.index_by(&.id.not_nil!)
        repositories = {} of Int64 => Repository?
        sight = {} of Int64 => Repositories::Visibility
        verdicts.each do |verdict|
          review = reviews[verdict.review_id]? || next
          agent = agents[verdict.agent_id]? || next
          next if conflict(review, agent)
          # An approval of files the reviewer's person may not see is not a review of them.
          seen = sight[verdict.agent_id] ||= Repositories::Visibility.for(agent)
          unless seen.everything?
            repository = repositories.fetch(review.repository_id) { repositories[review.repository_id] = Repository.find?(review.repository_id) }
            revision = by_id[verdict.revision_id]?
            next unless repository && revision && seen.sees?(repository, revision)
          end
          (result[verdict.revision_id] ||= [] of String) << agent.name
        end
        result
      end

      # The agents a person may ask to review `review`, by name.
      def self.eligible(review : Review) : Array(Agent)
        Agent.where(organization_id: review.organization_id, state: Agent::ACTIVE).order(name: :asc).all
          .select { |agent| conflict(review, agent).nil? && unseen(review, agent).nil? }
      end

      # The live review tasks of `review`, oldest first.
      def self.live(review : Review) : Array(AgentTask)
        AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::REVIEW, state: [AgentTask::QUEUED, AgentTask::CLAIMED])
          .order(id: :asc).all
      end

      # Hands `review` to `reviewer`. `by` is the person's login, or `POLICY` and the rule's name. Raises `Refused`.
      def self.request(review : Review, reviewer : Agent, by : String) : AgentTask
        if refused = refusal(review, reviewer)
          raise Refused.new(refused)
        end
        if live(review).any? { |task| task.agent_id == reviewer.id }
          raise Refused.new("#{reviewer.name} is already reviewing #{review.label}.")
        end
        earlier = AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::REVIEW).count.to_i
        task = AgentTask.new(review.organization_id, review.id.not_nil!, reviewer.id.not_nil!, instruction(review))
        task.kind = AgentTask::REVIEW
        task.round = earlier + 1
        task.requested_by = by
        task.save!
        Live.work(reviewer.id.not_nil!)
        Live.review(review, "task")
        task
      end

      # The agent a policy rule asks: one that may review, with the fewest live reviews, the oldest first.
      def self.pick(review : Review) : Agent?
        candidates = eligible(review)
        return if candidates.empty?
        busy = Hash(Int64, Int32).new(0)
        AgentTask.where(agent_id: candidates.map(&.id.not_nil!), kind: AgentTask::REVIEW, state: [AgentTask::QUEUED, AgentTask::CLAIMED])
          .all.each { |task| busy[task.agent_id] += 1 }
        candidates.min_by { |agent| {busy[agent.id.not_nil!], agent.id.not_nil!} }
      end

      # Called once a revision has been read and judged: when its policy rule asks for an agent review of this
      # agent's change, and nobody has given or is giving one for it, asks one. A review gets at most `AUTO_MAX`.
      def self.consider(review : Review, revision : Revision, requirements : Policy::Requirements) : AgentTask?
        wanted = requirements.agent_review || return
        return unless review.open? && review.by_agent? && counts?(review, revision)
        return if AgentVerdict.where(revision_id: revision.id.not_nil!).exists?
        return unless live(review).empty?
        asked = AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::REVIEW).all.count { |task| task.requested_by.try(&.starts_with?(POLICY)) }
        return if asked >= AUTO_MAX
        reviewer = pick(review) || return
        request(review, reviewer, "#{POLICY}#{wanted.rule}")
      rescue ex : Refused
        Log.warn { "reviewers: #{review.label} was not handed out: #{ex.message}" }
        nil
      end

      # A person takes a review back from the agent that has not finished it.
      def self.cancel(review : Review, task : AgentTask, by : String) : Nil
        raise Refused.new("That is not a review of #{review.label}.") unless task.review? && task.review_id == review.id
        raise Refused.new("#{task.state.capitalize} reviews cannot be withdrawn.") unless task.live?
        task.state = AgentTask::FAILED
        task.failure = "Withdrawn by @#{by}."
        task.finished_at = Time.utc
        task.save!
        Live.work(task.agent_id)
        Live.review(review, "task")
      end

      # Who asked, in words: "@ana" or "rule “agent-reviewed”".
      def self.asker(task : AgentTask) : String?
        by = task.requested_by || return
        (rule = by.lchop?(POLICY)) ? "rule “#{rule}”" : "@#{by}"
      end

      private def self.instruction(review : Review) : String
        "Review #{review.label}, #{review.title.strip[0, 120]}. Read the diff with vintage_get_review_diff, open a thread with " \
        "vintage_open_thread on each line that should change, then give your verdict with vintage_give_verdict."
      end

      private def self.author_person?(review : Review, reviewer : Agent) : Bool
        if user = review.author_user_id.try { |id| User.find?(id) }
          return true if user.github_id == reviewer.supervisor_github_id
        end
        review.author_name.lchop('@').compare(reviewer.supervisor_login, case_insensitive: true) == 0
      end
    end
  end
end
