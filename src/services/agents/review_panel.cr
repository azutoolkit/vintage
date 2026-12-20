module Vintage
  module Agents
    # What the review page says about agents reviewing the review: their verdicts, the reviews still being done, and
    # whom a person may ask.
    class ReviewPanel
      record Verdict, agent : String, verdict : String, revision : String, current : Bool, summary : String, counted : Bool
      record Working, task : AgentTask, agent : String, asker : String?

      getter verdicts : Array(Verdict)
      getter working : Array(Working)
      # The agents the viewer may ask, when they may ask at all.
      getter choices : Array(Agent)
      # The organization's rule that lets reviewer agents approve this revision, when one does.
      getter rule : String?
      # Why an `approve` does not count here, when a rule would let it but this change does not.
      getter uncounted : String?
      getter? can_ask : Bool

      def initialize(organization : Organization, review : Review, revisions : Array(Revision), can_write : Bool)
        target = Reviews::Standing.target(revisions)
        status = target.try { |revision| Reviews::Standing.of(organization, revision) }
        @rule = status.try(&.requirements.agent_review).try(&.rule)
        counted = status.try(&.counted_agents) || [] of String
        @uncounted = uncounted(review, target) if @rule
        found = AgentVerdict.where(review_id: review.id.not_nil!).order(id: :desc).all
        tasks = Reviewers.live(review)
        names = Agent.where(id: (found.map(&.agent_id) + tasks.map(&.agent_id)).uniq).all.to_h { |agent| {agent.id.not_nil!, agent.name} }
        labels = revisions.to_h { |revision| {revision.id.not_nil!, revision.label} }
        @verdicts = found.map do |verdict|
          name = names[verdict.agent_id]? || "agent"
          current = verdict.revision_id == target.try(&.id)
          Verdict.new(name, verdict.verdict, labels[verdict.revision_id]? || "", current, verdict.summary, current && counted.includes?(name))
        end
        @working = tasks.map { |task| Working.new(task, names[task.agent_id]? || "agent", Reviewers.asker(task)) }
        @can_ask = can_write && review.open?
        busy = tasks.map(&.agent_id).to_set
        @choices = @can_ask ? Reviewers.eligible(review).reject { |agent| busy.includes?(agent.id.not_nil!) } : [] of Agent
      end

      def shown? : Bool
        !verdicts.empty? || !working.empty? || !choices.empty?
      end

      private def uncounted(review : Review, target : Revision?) : String?
        return "Agent approvals count only on an agent's change; a person wrote this one." unless review.by_agent?
        return if target.nil? || Reviewers.counts?(review, target)
        "Agent approvals do not count on a change of high risk: people approve this one."
      end
    end
  end
end
