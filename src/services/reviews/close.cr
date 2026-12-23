module Vintage
  module Reviews
    # Ending a review without landing it, and taking that back.
    module Close
      # Why `user` cannot close `review`, or nil when they can: its author, or anyone who may write to the repository.
      def self.refusal(review : Review, user : User, can_write : Bool) : String?
        return "#{review.label} has already landed." if review.status == Review::LANDED
        return "#{review.label} is already closed." unless review.open?
        return "Closing #{review.label} needs write access to its repository, or to be its author." unless can_write || review.author_user_id == user.id
        nil
      end

      def self.reopen_refusal(review : Review, user : User, can_write : Bool) : String?
        return "#{review.label} is #{review.status}; only a closed review can be reopened." unless review.closed?
        return "Reopening #{review.label} needs write access to its repository, or to be its author." unless can_write || review.author_user_id == user.id
        nil
      end

      # Closes the review. Whatever it had in the landing queue leaves it, and its agents have nothing left to do.
      def self.run(review : Review, by : String) : Nil
        return unless review.open?
        leave_queue(review, by)
        Review.where(id: review.id.not_nil!).update_all(status: Review::CLOSED, closed_at: Time.utc, closed_by: by, updated_at: Time.utc)
        review.status = Review::CLOSED
        review.closed_by = by
        Agents::Tasks.retire(review, by)
        Live.review(review, "review")
      end

      def self.reopen(review : Review) : Nil
        return unless review.closed?
        Review.where(id: review.id.not_nil!).update_all(status: Review::OPEN, closed_at: nil, closed_by: nil, updated_at: Time.utc)
        review.status = Review::OPEN
        review.closed_by = nil
        Live.review(review, "review")
        # Its branches may have moved while nobody looked.
        Background.check_conflicts(review.repository_id)
      end

      # The change reached its branch on GitHub without Vintage: someone merged the pull request there.
      def self.merged_elsewhere(review : Review, by : String) : Nil
        return unless review.open?
        leave_queue(review, by)
        Review.where(id: review.id.not_nil!).update_all(status: Review::LANDED, closed_at: Time.utc, closed_by: by, updated_at: Time.utc)
        review.status = Review::LANDED
        review.closed_by = by
        Agents::Tasks.retire(review, by)
        Repository.find?(review.repository_id).try do |repository|
          Landing::Feed.add(repository, "merged", "#{review.label} was merged on GitHub by #{by}, outside Vintage.", review)
        end
        Live.review(review, "landing")
      end

      private def self.leave_queue(review : Review, by : String) : Nil
        waiting = review.land_requested_at || LandingEntry.where(review_id: review.id.not_nil!, state: LandingEntry::LIVE).exists?
        return unless waiting
        Repository.find?(review.repository_id).try { |repository| Landing::Queue.cancel(review, repository, by) }
      end
    end
  end
end
