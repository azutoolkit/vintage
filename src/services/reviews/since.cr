module Vintage
  module Reviews
    # What the latest revision holds that the viewer has not looked at: the revision to compare it with, and how many
    # instructions it answers. Gone once the viewer approves or comments on the latest revision.
    class Since
      getter from : Revision
      getter to : Revision
      # Instructions the agent answered with `to`.
      getter answered : Int32
      # Whether `from` is one the viewer approved or commented on, and not only the revision before.
      getter? reviewed : Bool

      def initialize(@from : Revision, @to : Revision, @answered : Int32, @reviewed : Bool)
      end

      # nil when there is nothing to catch up on: also for whoever wrote the change.
      def self.for(review : Review, revisions : Array(Revision), user : User) : Since?
        return if review.author_user_id == user.id
        ready = revisions.select(&.ready?)
        latest = ready.last? || return
        previous = ready[-2]? || return
        seen = seen(review, ready, user)
        return if seen.try(&.number) == latest.number
        answered = AgentTask.where(review_id: review.id.not_nil!, kind: AgentTask::INSTRUCTION, state: AgentTask::DONE,
          result_revision_id: latest.id.not_nil!).count.to_i
        return if seen.nil? && answered.zero?
        new(seen || previous, latest, answered, !seen.nil?)
      end

      # The newest revision the viewer said something about: approved it, or commented while it was the latest.
      private def self.seen(review : Review, ready : Array(Revision), user : User) : Revision?
        id = review.id.not_nil!
        numbers = [] of Int32
        if github_id = user.github_id
          given = Approval.where(review_id: id, github_user_id: github_id).all.map(&.revision_id)
          ready.each { |revision| numbers << revision.number if given.includes?(revision.id) }
        end
        Comment.where(review_id: id, author_user_id: user.id.not_nil!).all.each do |comment|
          at = comment.created_at || next
          ready.reverse.find { |revision| revision.created_at.try { |made| made <= at } }.try { |revision| numbers << revision.number }
        end
        newest = numbers.max? || return
        ready.find { |revision| revision.number == newest }
      end
    end
  end
end
