module Vintage
  module Landing
    # The landing side of one review for one viewer: where it stands and what the viewer can do about it.
    class Panel
      getter standing : Standing
      # The agent's repair of a change that did not land, when one was asked for.
      getter repair : AgentTask?
      getter? can_request : Bool
      # Why the viewer cannot ask yet although they otherwise could: the revision does more than its review says
      # and is not approved (`Queue.held`).
      getter held : String?
      getter? can_cancel : Bool
      # What asking would do now: land at once, or wait for approvals.
      getter? ready : Bool
      # The landed commit a viewer with write access may take back out, when the review has landed.
      getter revertible : String?

      def initialize(organization : Organization, review : Review, repository : Repository, can_write : Bool)
        @standing = standing = Standing.of(review, repository)
        @repair = AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::LANDING_REPAIRS).order(id: :desc).first
        open = review.open? && Queue.blocker(review, repository).nil?
        asked = !review.land_requested_at.nil?
        requestable = can_write && open && !standing.live? && (!asked || standing.stopped?)
        @held = requestable ? Queue.held(organization, review, repository) : nil
        @can_request = requestable && @held.nil?
        @can_cancel = can_write && review.open? && (standing.live? || standing.state == "requested")
        @ready = open && Queue.refusal(organization, review, repository).nil?
        landed = standing.state == "landed" ? standing.entry.try(&.landed_sha) : nil
        @revertible = landed if can_write && repository.landing_enabled && !repository.archived
      end

      def shown? : Bool
        !standing.state.in?("none", "off") || can_request? || !held.nil?
      end

      def headline : String
        return "Already there" if standing.already_there?
        {"landed" => "Landed", "testing" => "Testing", "queued" => "Queued", "failed" => "Did not land",
         "conflict" => "Conflict", "requested" => "Waiting for approval"}.fetch(standing.state, held ? "Held by mismatch" : "Not queued")
      end

      def action(label : String) : String
        return "Try landing again" if standing.stopped?
        ready? ? "Land #{label}" : "Land when approved"
      end
    end
  end
end
