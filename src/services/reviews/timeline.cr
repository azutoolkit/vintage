module Vintage
  module Reviews
    # What happened to a review besides what was said in its threads, oldest first: its revisions, the approvals and
    # verdicts they got, and its way to the default branch. The Activity part of the page puts the threads between.
    module Timeline
      OPENED   = "opened"
      REVISION = "revision"
      APPROVAL = "approval"
      VERDICT  = "verdict"
      LANDING  = "landing"
      CLOSED   = "closed"

      # `revision` is the number of the revision the event is about; `agent` whether an agent did it.
      record Event, kind : String, at : Time, who : String, text : String, revision : Int32? = nil, agent : Bool = false

      VERDICTS = {
        AgentVerdict::APPROVE => "approved", AgentVerdict::CHANGES => "asked for changes on", AgentVerdict::COMMENT => "commented on",
      }

      # `visibility` is the viewer's, for this review: a line of the landing feed can name files.
      def self.of(review : Review, repository : Repository, revisions : Array(Revision), visibility : Repositories::Visibility) : Array(Event)
        numbers = revisions.to_h { |revision| {revision.id.not_nil!, revision.number} }
        events = [] of Event
        review.created_at.try { |at| events << Event.new(OPENED, at, review.author_name, "opened this review", agent: review.by_agent?) }
        revisions.each do |revision|
          at = revision.created_at || next
          next if revision.number == 1
          events << Event.new(REVISION, at, revision.author_name, "pushed #{revision.label}", revision.number, revision.author_name == review.author_name && review.by_agent?)
        end
        events.concat(approvals(review, numbers)).concat(verdicts(review, numbers))
        LandingEvent.where(repository_id: review.repository_id, review_id: review.id.not_nil!).all.each do |event|
          event.created_at.try { |at| events << Event.new(LANDING, at, "", visibility.scrub(repository, event.line)) }
        end
        if review.closed? && (at = review.closed_at)
          events << Event.new(CLOSED, at, review.closed_by || "Someone", "closed this review")
        end
        events.sort_by! { |event| {event.at, event.kind} }
      end

      private def self.approvals(review : Review, numbers : Hash(Int64, Int32)) : Array(Event)
        Approval.where(review_id: review.id.not_nil!).all.compact_map do |approval|
          at = approval.created_at
          number = numbers[approval.revision_id]?
          Event.new(APPROVAL, at, "@#{approval.login}", "approved v#{number}", number) if at && number
        end
      end

      private def self.verdicts(review : Review, numbers : Hash(Int64, Int32)) : Array(Event)
        found = AgentVerdict.where(review_id: review.id.not_nil!).all
        return [] of Event if found.empty?
        names = Agent.where(id: found.map(&.agent_id).uniq!).all.to_h { |agent| {agent.id.not_nil!, agent.name} }
        found.compact_map do |verdict|
          at = verdict.created_at
          number = numbers[verdict.revision_id]?
          Event.new(VERDICT, at, names[verdict.agent_id]? || "agent", "#{VERDICTS[verdict.verdict]? || "answered on"} v#{number}", number, true) if at && number
        end
      end
    end
  end
end
