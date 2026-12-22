module Vintage
  module Reviews
    # Where revisions stand against the policy: what each needs and which approvals count.
    module Standing
      # The status of each revision, by its id. Revisions that are not ready have none.
      def self.for(organization : Organization, revisions : Array(Revision)) : Hash(Int64, Policy::Status)
        ready = revisions.select(&.ready?)
        result = {} of Int64 => Policy::Status
        return result if ready.empty?

        teams = Policy::Teams.for(organization)
        approvals = Approval.where(revision_id: ready.map(&.id.not_nil!)).order(created_at: :asc).all.group_by(&.revision_id)
        reviews = Review.where(id: ready.map(&.review_id).uniq).all
        supervisors = Agents::Registry.supervisors(reviews)
        by_id = reviews.index_by(&.id.not_nil!)
        records = Agents::Trust.for(reviews.compact_map(&.agent_id))
        proofs = Proof.where(revision_id: ready.map(&.id.not_nil!)).all.index_by(&.revision_id)
        votes = Agents::Reviewers.votes(by_id, ready)
        ready.each do |revision|
          id = revision.id.not_nil!
          review = by_id[revision.review_id]? || next
          requirements = Revisions::Judge.refresh(revision, organization, review)
          proven = proofs[id]?.try { |proof| Policy::Status::Proven.new(proof.state, proof.reason) } || Policy::Status::Proven.none
          trusted = Agents::Trust.applies?(requirements, review, revision, proven, records)
          result[id] = Policy::Status.for(requirements, approvals[id]? || [] of Approval, teams,
            excluded(supervisors[revision.review_id]?), proven, trusted,
            votes[id]? || [] of String, Agents::Reviewers.counts?(review, revision))
        end
        result
      end

      # Whose approval does not count for a team on `review`: the person supervising the agent that opened it.
      def self.excluded(review : Review) : Set(Int64)
        excluded(Agents::Registry.supervisors([review])[review.id.not_nil!]?)
      end

      private def self.excluded(supervisor : Int64?) : Set(Int64)
        supervisor ? Set{supervisor} : Set(Int64).new
      end

      def self.of(organization : Organization, revision : Revision) : Policy::Status?
        self.for(organization, [revision])[revision.id.not_nil!]?
      end

      # The revision an approval is given to: the latest one, unless reading it failed. nil while it is being read.
      def self.target(revisions : Array(Revision)) : Revision?
        candidate = revisions.reverse.find { |revision| !revision.failed? }
        candidate if candidate && candidate.ready?
      end
    end

    # Giving and taking back approvals.
    module Approve
      # Why `user` cannot approve `review` now, or nil when they can. `target` is `Standing.target`.
      # `visibility` is the viewer's: approving a revision takes seeing every file it changes.
      def self.refusal(review : Review, repository : Repository, target : Revision?, user : User, can_write : Bool,
                       visibility : Repositories::Visibility) : String?
        return "This review is #{review.status}; there is nothing to approve." unless review.open?
        return "Nothing can be approved until the latest revision has been read." unless target
        return "Sign in with GitHub to approve: approvals are counted by GitHub account." unless user.github_id
        return "You opened this review. Someone else approves it." if review.author_user_id == user.id && !alone?(review, user)
        return "Approving needs write access to #{repository.full_name} on GitHub." unless can_write
        return UNSEEN unless visibility.sees?(repository, target)
        return TYPED if Conflicts::Draft.typed_by?(review, user) && !alone?(review, user)
        nil
      end

      # Whether `user` is the only member of the review's organization and its policy says `sole_maintainer`:
      # then nobody else could approve, and the author may. A policy that cannot be read allows nothing.
      def self.alone?(review : Review, user : User) : Bool
        return false unless (github_id = user.github_id) && (organization = Organization.find?(review.organization_id))
        text = organization.policy
        return false if text.nil? || !text.includes?("sole_maintainer")
        return false unless Policy::Document.parse(text).sole_maintainer?
        Membership.where(organization_id: organization.id.not_nil!).all.map(&.github_user_id) == [github_id]
      rescue Policy::Invalid
        false
      end

      # Whether `revision` does more than its review says (`Intent`). Approving it then takes saying so:
      # `ACKNOWLEDGED` in the approval form, checked by the endpoint that writes the approval.
      def self.flagged?(review : Review, revision : Revision) : Bool
        !Intent.refresh(revision, review).empty?
      end

      UNSEEN       = "Some files of this revision are hidden from you by the organization's rules. Someone who sees all of it approves it."
      TYPED        = "You wrote lines of this change when you resolved its conflicts. Someone else approves it."
      ACKNOWLEDGED = "1"
      UNREAD       = "This revision does more than its review says. Tick that you have read that, then approve."

      # A revision may be approved in a batch when all of it is mechanical, it waits only for approvals that
      # anyone with write access can give, and it does nothing beyond what its review says.
      def self.batchable?(revision : Revision, status : Policy::Status) : Bool
        Semantic::Risk.from(revision.risk).low? && !revision.risk.nil? && status.anyone_only? && !Intent.beyond?(revision)
      end

      def self.by(revision : Revision, user : User) : Approval?
        user.github_id.try { |id| Approval.find_by(revision_id: revision.id.not_nil!, github_user_id: id) }
      end

      # Records the approval; giving it twice changes nothing.
      def self.give(review : Review, revision : Revision, user : User) : Approval
        by(revision, user) || begin
          approval = Approval.new(review.id.not_nil!, revision.id.not_nil!, user.github_id.not_nil!, user.login || "user-#{user.github_id}", user.id)
          approval.save!
          review.touch
          Live.review(review, "approval")
          Notify.approved(review, revision, user)
          Landing::Queue.consider(review)
          approval
        end
      end

      def self.withdraw(review : Review, revision : Revision, user : User) : Bool
        return false unless approval = by(revision, user)
        approval.delete!
        review.touch
        Live.review(review, "approval")
        true
      end
    end
  end
end
