module Vintage
  module Landing
    # Who is waiting to land. A review gets in when someone with write access (or its own agent) asked for it
    # and its latest revision has what the policy asks; `Orchestrator` takes it from there.
    module Queue
      # Why `review` cannot be queued now; nil when it can.
      def self.refusal(organization : Organization, review : Review, repository : Repository) : String?
        return "#{review.label} has already landed." if review.status == Review::LANDED
        return "#{review.label} is #{review.status}." unless review.open?
        return off(repository) unless repository.landing_enabled
        return "#{repository.full_name} is archived on GitHub." if repository.archived
        if parent = waits_on(review, repository)
          return parent
        end
        target = target(review)
        return "The latest revision of #{review.label} has not been read yet." unless target
        status = Reviews::Standing.of(organization, target)
        return "#{review.label} cannot be judged yet." unless status
        return nil if status.satisfied?
        missing = status.open.map(&.sentence)
        status.proof_line.try { |line| missing << line.sentence unless line.met? }
        "#{review.label} cannot land yet. #{missing.join(" ")}"
      end

      # What a requested landing waits for: "its approvals", "its proof" or both.
      def self.awaited(organization : Organization, review : Review) : String
        status = target(review).try { |revision| Reviews::Standing.of(organization, revision) }
        return "its approvals" unless status && !status.proof_met?
        status.open.empty? ? "its proof" : "its approvals and its proof"
      end

      def self.off(repository : Repository) : String
        "Landing through Vintage is off for #{repository.full_name}. An owner turns it on under Settings, Repositories."
      end

      # Whether asking makes sense at all: the request is kept and acted on once the policy is satisfied.
      def self.blocker(review : Review, repository : Repository) : String?
        return "#{review.label} has already landed." if review.status == Review::LANDED
        return "#{review.label} is #{review.status}." unless review.open?
        return off(repository) unless repository.landing_enabled
        return "#{repository.full_name} is archived on GitHub." if repository.archived
        waits_on(review, repository)
      end

      # Why asking is held back: the latest revision does more than its review says and does not have what the
      # policy asks of it yet. Asking ahead of the approvals is for changes that are what they say; once this one
      # has them (each given knowing the mismatch) it is asked for like any other.
      def self.held(organization : Organization, review : Review, repository : Repository) : String?
        return unless review.open?
        target = target(review) || return
        return unless Reviews::Approve.flagged?(review, target)
        return if Reviews::Standing.of(organization, target).try(&.satisfied?)
        "#{review.label} does more than its review says. It can be asked to land once #{target.label} has its approvals, or once the mismatch is resolved."
      end

      # Records that `by` wants the review landed and queues it if it is ready. Returns what to tell them.
      def self.request(organization : Organization, review : Review, repository : Repository, by : String) : String
        Review.where(id: review.id.not_nil!).update_all(land_requested_at: Time.utc, land_requested_by: by, updated_at: Time.utc)
        review.land_requested_at = Time.utc
        review.land_requested_by = by
        if entry = consider(organization, review, repository, again: true)
          place = position(entry)
          Live.review(review, "landing")
          return "#{review.label} is queued to land. #{Hold::SENTENCE}" if Hold.on?
          place <= 1 ? "#{review.label} is next to land." : "#{review.label} is queued to land, number #{place} in line."
        else
          Live.review(review, "landing")
          "#{review.label} lands as soon as it has #{awaited(organization, review)}."
        end
      end

      # Queues the review if it was asked for and is ready. A revision that already failed or conflicted is not
      # queued again by itself (`again` is a person or agent asking once more).
      def self.consider(organization : Organization, review : Review, repository : Repository, again : Bool = false) : LandingEntry?
        return unless review.land_requested_at && refusal(organization, review, repository).nil?
        target = target(review) || return
        entries = LandingEntry.where(review_id: review.id.not_nil!).order(id: :desc).all
        live = entries.find(&.live?)
        return live if live && live.revision_id == target.id
        return if !again && entries.any? { |entry| entry.revision_id == target.id && entry.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT) }

        entry = LandingEntry.new(review.organization_id, repository.id.not_nil!, review.id.not_nil!, target.id.not_nil!,
          review.land_requested_by || review.author_name)
        entry.save!
        Feed.add(repository, "queued", "#{review.label} was queued by #{entry.requested_by}.", review)
        Background.land(repository.id.not_nil!)
        entry
      end

      # Reads the review again: whoever calls may hold it from before the request was made.
      def self.consider(review : Review) : Nil
        review = Review.find?(review.id.not_nil!) || return
        return unless review.land_requested_at && review.open?
        organization = Organization.find?(review.organization_id) || return
        repository = Repository.find?(review.repository_id) || return
        consider(organization, review, repository)
      end

      # A new revision of the review was read: what was queued for the old one leaves the line, and the new one
      # joins it if it needs nothing more.
      def self.revised(review : Review) : Nil
        if LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LIVE).exists?
          Background.land(review.repository_id)
        end
        consider(review)
      end

      # Takes the request back. A change already under test leaves its batch, which is tested again without it.
      def self.cancel(review : Review, repository : Repository, by : String) : Nil
        Review.where(id: review.id.not_nil!).update_all(land_requested_at: nil, land_requested_by: nil, updated_at: Time.utc)
        entries = LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LIVE).all
        entries.each { |entry| finish(entry, LandingEntry::CANCELLED, "Taken out of the queue by #{by}.") }
        # A request made before the approvals never reached the line.
        line = entries.empty? ? "#{by} took back the request to land #{review.label}." : "#{review.label} was taken out of the queue by #{by}."
        Feed.add(repository, "cancelled", line, review)
        Live.review(review, "landing")
        Background.land(repository.id.not_nil!)
      end

      def self.finish(entry : LandingEntry, state : String, failure : String? = nil) : Nil
        entry.state = state
        entry.failure = failure
        entry.finished_at = Time.utc
        entry.save!
      end

      # The review's place in its repository's line, counting from 1.
      # The entry's place among those waiting for their turn; what is under test is not counted.
      def self.position(entry : LandingEntry) : Int32
        line = LandingEntry.where(repository_id: entry.repository_id, state: LandingEntry::QUEUED).order(id: :asc).all
        (line.index { |other| other.id == entry.id } || 0) + 1
      end

      def self.target(review : Review) : Revision?
        Reviews::Standing.target(Revision.where(review_id: review.id.not_nil!).order(number: :asc).all)
      end

      # A review stacked on another lands after it.
      private def self.waits_on(review : Review, repository : Repository) : String?
        return nil if review.base_ref == repository.default_branch
        parent = review.parent_review_id.try { |id| Review.find?(id) }
        return "#{review.label} goes into “#{review.base_ref}”. Vintage lands onto #{repository.default_branch} only." unless parent
        return nil if parent.status == Review::LANDED
        "#{review.label} is stacked on #{parent.label} and lands after it."
      end
    end
  end
end
