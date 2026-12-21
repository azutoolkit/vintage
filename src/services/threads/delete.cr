module Vintage
  module Threads
    # Deletes a comment. Its text is erased, never only hidden. Alone in its thread, the thread goes with it;
    # with replies after it, a row saying who deleted it keeps the replies readable.
    class Delete
      # Who may: whoever wrote it, and the organization's owners.
      def self.may?(comment : Comment, user : User, owner : Bool) : Bool
        return false if comment.erased?
        owner || (!user.id.nil? && comment.author_user_id == user.id)
      end

      # True when the thread went with the comment.
      def call(review : Review, comment : Comment, by : String) : Bool
        raise Refused.new("That comment is already deleted.") if comment.erased?
        thread = ReviewThread.find?(comment.thread_id) || raise Refused.new("That comment's thread is gone.")
        raise Refused.new("That comment is not part of #{review.label}.") unless thread.review_id == review.id
        id = comment.id.not_nil!
        tasks = AgentTask.where(comment_id: id).all
        gone = VintageDB.transaction do
          others = Comment.where(thread_id: thread.id.not_nil!).all.reject { |other| other.id == id || other.erased? }
          tasks.each { |task| Agents::Tasks.withdraw(task, by) }
          if others.empty?
            AgentTask.where(thread_id: thread.id.not_nil!).all.each(&.delete!)
            Comment.where(thread_id: thread.id.not_nil!).all.each(&.delete!)
            thread.delete!
            true
          else
            comment.body = ""
            comment.deleted_by = by
            comment.instruction = false
            comment.save!
            false
          end
        end.as(Bool)
        Live.review(review, "thread")
        gone
      end
    end
  end
end
