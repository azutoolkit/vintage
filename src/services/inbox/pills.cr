module Vintage
  # The one thing to say about a review in the inbox: what stopped it, what is happening to it, or what it waits
  # for. The first that applies wins, so a row never says two things and the filters count what the rows say.
  module Inbox::Pills
    BLOCKED  = "blocked"
    LANDING  = "landing"
    WORKING  = "working"
    NEEDS    = "needs"
    READY    = "ready"
    APPROVED = "approved"
    WAITING  = "waiting"

    # `words` is what the row shows, `detail` the whole of it: the title of the row's pill and what a screen reader says.
    record Pill, kind : String, words : String, detail : String

    # The pill of each review, by its id; a review that is still being read has none. `needed` are the reviews the
    # viewer can approve now (`Views.needs`).
    def self.for(rows : Array(Reviews::Listing::Row), standing : Hash(Int64, Policy::Status), needed : Set(Int64)) : Hash(Int64, Pill)
      ids = rows.map(&.review.id.not_nil!)
      result = {} of Int64 => Pill
      return result if ids.empty?
      entries = LandingEntry.where(review_id: ids).order(id: :asc).all.index_by(&.review_id)
      tasks = AgentTask.where(review_id: ids, state: [AgentTask::QUEUED, AgentTask::CLAIMED]).all.reject(&.review?).group_by(&.review_id)
      rows.each do |row|
        id = row.review.id.not_nil!
        status = row.target.try { |target| standing[target.id.not_nil!]? }
        pill = stopped(row, entries[id]?, status) || landing(row, entries[id]?) || working(row, tasks[id]?) ||
               approval(row, status, needed.includes?(id))
        result[id] = pill if pill
      end
      result
    end

    private def self.stopped(row, entry : LandingEntry?, status : Policy::Status?) : Pill?
      branch = row.review.base_ref
      target = row.target
      if entry && target && entry.revision_id == target.id && entry.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT)
        return Pill.new(APPROVED, "Already on #{branch}", "Nothing is left to land: #{branch} already has this change") if Landing::Failure.already_there?(entry)
        return Pill.new(BLOCKED, "Did not land", "Did not land: #{Insights::Words.reason(Landing::Failure.kind(entry.state, entry.failure)).downcase}") unless entry.state == LandingEntry::CONFLICT
      end
      return Pill.new(BLOCKED, "Conflict", "Conflicts with #{branch}") if target && (row.conflicts || (entry && entry.revision_id == target.id && entry.state == LandingEntry::CONFLICT))
      Pill.new(BLOCKED, "Proof failed", "Not proved") if status.try(&.proven.state) == Proof::UNPROVED
    end

    private def self.landing(row, entry : LandingEntry?) : Pill?
      return unless entry && entry.live?
      where = entry.state == LandingEntry::TESTING ? "Being tested on top of #{row.repository.default_branch}" : "In line to land"
      Pill.new(LANDING, "Landing", where)
    end

    private def self.working(row, tasks : Array(AgentTask)?) : Pill?
      return if tasks.nil? || tasks.empty?
      name = row.review.author_name
      return Pill.new(WORKING, "Agent working", "#{name} is working on it") if tasks.any? { |task| task.state == AgentTask::CLAIMED }
      Pill.new(WORKING, "Waiting for agent", "#{name} has not picked up #{tasks.size == 1 ? "its instruction" : "its #{tasks.size} instructions"} yet")
    end

    private def self.approval(row, status : Policy::Status?, needed : Bool) : Pill?
      return unless status
      if status.satisfied?
        said = status.waived? ? "No approval needed" : "Approved"
        return Pill.new(APPROVED, said, said) unless lands?(row)
        return Pill.new(READY, "Ready to land", "#{said}, ready to land")
      end
      return Pill.new(NEEDS, "Needs your approval", "Needs your approval. In all it needs #{status.waiting_for}") if needed
      Pill.new(WAITING, "Needs #{status.waiting_for}", "Needs #{status.waiting_for}")
    end

    # Whether Vintage lands the review once somebody asks: its repository lands, and it goes into the branch that does.
    private def self.lands?(row) : Bool
      row.repository.landing_enabled && !row.repository.archived && row.review.base_ref == row.repository.default_branch
    end
  end
end
