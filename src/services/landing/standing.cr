module Vintage
  module Landing
    # Where one review stands on its way to the default branch, in words a page or an agent can show.
    class Standing
      getter state : String
      getter sentence : String
      getter entry : LandingEntry?
      # What CI said about the commit under test, while there is one.
      getter checks : Array(Check)

      def initialize(@state : String, @sentence : String, @entry : LandingEntry? = nil, @checks : Array(Check) = [] of Check)
      end

      def self.of(review : Review, repository : Repository) : Standing
        entries = LandingEntry.where(review_id: review.id.not_nil!).order(id: :desc).all
        branch = repository.default_branch
        if review.status == Review::LANDED
          landed = entries.find { |entry| entry.state == LandingEntry::LANDED }
          sha = landed.try(&.landed_sha)
          return new("landed", sha ? "Landed on #{branch} as #{sha[0, 7]}." : "Landed on #{branch}.", landed)
        end
        return new("none", "") unless review.open?
        return new("off", "") unless repository.landing_enabled

        latest = entries.first?
        target = Queue.target(review)
        if latest && latest.state == LandingEntry::TESTING
          sha = latest.merge_sha
          checks = sha ? Checks.of(repository, sha) : [] of Check
          others = latest.batch_id.try { |batch| LandingEntry.where(batch_id: batch, state: LandingEntry::TESTING).count.to_i - 1 } || 0
          beside = others > 0 ? " with #{others} other #{others == 1 ? "change" : "changes"}" : ""
          waits = repository.waits_for_checks? ? "It lands when its checks pass." : "It lands in a moment."
          return new("testing", Hold::SENTENCE, latest, checks) if Hold.on?
          return new("testing", "Being tested on top of #{branch}#{beside}#{sha ? " as #{sha[0, 7]}" : ""}. #{waits}", latest, checks)
        end
        if latest && latest.state == LandingEntry::QUEUED
          place = Queue.position(latest)
          busy = LandingEntry.where(repository_id: latest.repository_id, state: LandingEntry::TESTING).exists?
          first = busy ? "Next in line, after what is under test on #{branch}." : "Next to land on #{branch}."
          return new("queued", Hold::SENTENCE, latest) if Hold.on?
          return new("queued", place <= 1 ? first : "Queued to land, number #{place} in line.", latest)
        end
        if latest && target && latest.revision_id == target.id && latest.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT)
          return new(latest.state, latest.failure || "It did not land.", latest)
        end
        if review.land_requested_at
          by = review.land_requested_by
          awaited = Organization.find?(review.organization_id).try { |organization| Queue.awaited(organization, review) } || "its approvals"
          return new("requested", "Lands as soon as it has #{awaited}#{by ? ", asked by #{by}" : ""}.")
        end
        new("none", "")
      end

      def live? : Bool
        state.in?("testing", "queued")
      end

      def stopped? : Bool
        state.in?("failed", "conflict")
      end

      # Stopped because the default branch already has the change: nobody has to repair anything.
      def already_there? : Bool
        stopped? && entry.try { |entry| Failure.already_there?(entry) } == true
      end
    end
  end
end
