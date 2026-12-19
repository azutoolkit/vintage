module Vintage
  module Threads
    # Starts a thread on a line of a revision's diff, or on the change as a whole, and adds replies.
    class Open
      # `path` and `line` together name a line of `revision`'s diff; without them the thread is about the
      # whole change.
      def call(review : Review, revision : Revision, author : Reviews::Author, body : String,
               path : String? = nil, side : String = ReviewThread::NEW_SIDE, line : Int32? = nil,
               instruct : Bool = false) : ReviewThread
        text = clean(body)
        raise Refused.new("#{revision.label} belongs to another review") unless revision.review_id == review.id
        thread = ReviewThread.new(review.organization_id, review.id.not_nil!, revision.id.not_nil!, author.name)
        thread.author_kind = author.kind
        thread.author_user_id = author.user_id
        thread.agent_id = author.agent_id
        place(thread, revision, path, side, line) if path || line

        first = VintageDB.transaction do
          thread.comments_count = 1
          thread.save!
          added = comment(thread, author, text, instruct)
          Agents::Tasks.request(review, thread, added) if instruct
          review.touch
          added
        end.as(Comment)
        Live.review(review, "thread")
        Notify.comment(review, thread, first)
        wake(review) if instruct
        thread
      end

      def reply(review : Review, thread : ReviewThread, author : Reviews::Author, body : String, instruct : Bool = false) : Comment
        text = clean(body)
        comment = VintageDB.transaction do
          added = comment(thread, author, text, instruct)
          thread.comments_count += 1
          thread.save!
          Agents::Tasks.request(review, thread, added) if instruct
          review.touch
          added
        end.as(Comment)
        Live.review(review, "thread")
        Notify.comment(review, thread, comment)
        wake(review) if instruct
        comment
      end

      # After the instruction is committed: an agent told earlier would look and find nothing.
      private def wake(review : Review) : Nil
        review.agent_id.try { |agent| Live.work(agent) }
      end

      private def clean(body : String) : String
        text = body.gsub("\r\n", "\n").strip
        raise Refused.new("Write something first") if text.empty?
        raise Refused.new("Keep it under #{BODY_MAX} characters") if text.size > BODY_MAX
        text
      end

      private def comment(thread : ReviewThread, author : Reviews::Author, text : String, instruct : Bool) : Comment
        comment = Comment.new(thread.id.not_nil!, thread.review_id, author.name, text)
        comment.author_kind = author.kind
        comment.author_user_id = author.user_id
        comment.agent_id = author.agent_id
        comment.instruction = instruct
        comment.save!
        comment
      end

      private def place(thread : ReviewThread, revision : Revision, path : String?, side : String, line : Int32?) : Nil
        raise Refused.new("Name both the file and the line, or neither") unless path && line
        raise Refused.new("#{revision.label} has not been read yet") unless revision.ready?
        side = ReviewThread::NEW_SIDE unless side == ReviewThread::OLD_SIDE
        file = RevisionFile.where(revision_id: revision.id.not_nil!, path: path).first ||
               raise Refused.new("#{path} is not a file of #{revision.label}")
        row = Anchor.row(file.to_change.hunks, side, line) ||
              raise Refused.new("Line #{line} of #{path} is not part of #{revision.label}'s diff")
        thread.path = thread.origin_path = path
        thread.side = side
        thread.line = thread.origin_line = line
        thread.snippet = row.text[0, SNIPPET_MAX]
      end
    end

    # Who may close a thread: whoever started it, the review's author, or anyone who may write to the repository.
    def self.may_resolve?(thread : ReviewThread, review : Review, user : User, can_write : Bool) : Bool
      can_write || (thread.author_user_id == user.id && !user.id.nil?) || (review.author_user_id == user.id && !user.id.nil?)
    end

    def self.resolve(review : Review, thread : ReviewThread, by : String) : Nil
      return unless thread.open?
      thread.state = ReviewThread::RESOLVED
      thread.resolved_by = by
      thread.save!
      Live.review(review, "thread")
    end

    def self.reopen(review : Review, thread : ReviewThread) : Nil
      return if thread.open?
      thread.state = ReviewThread::OPEN
      thread.resolved_by = nil
      thread.save!
      Live.review(review, "thread")
    end
  end
end
