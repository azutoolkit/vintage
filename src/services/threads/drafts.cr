module Vintage
  module Threads
    # Comments a person is collecting on a review before sending them together (`Batch`). A draft belongs to
    # its author and nobody else reads it: every method here takes the user and asks only for that user's rows.
    module Drafts
      MAX = 50

      def self.of(review : Review, user : User) : Array(DraftComment)
        id = user.id || return [] of DraftComment
        DraftComment.where(review_id: review.id.not_nil!, user_id: id).order(id: :asc).all
      end

      def self.find(review : Review, user : User, id : Int64) : DraftComment?
        DraftComment.where(id: id, review_id: review.id.not_nil!, user_id: user.id.not_nil!).first
      end

      # Checked like a thread, so a draft that was kept can be posted: the line must be in the revision's diff.
      def self.add(review : Review, revision : Revision, user : User, body : String, path : String? = nil,
                   side : String = ReviewThread::NEW_SIDE, line : Int32? = nil) : DraftComment
        text = Open.clean(body)
        raise Refused.new("#{revision.label} belongs to another review") unless revision.review_id == review.id
        raise Refused.new("A batch holds #{MAX} comments. Send these first.") if of(review, user).size >= MAX
        draft = DraftComment.new(review.id.not_nil!, revision.id.not_nil!, user.id.not_nil!, text)
        if found = Place.of(revision, path, side, line)
          draft.path = found.path
          draft.side = found.side
          draft.line = found.line
        end
        draft.save!
        draft
      end

      def self.edit(draft : DraftComment, body : String) : Nil
        draft.body = Open.clean(body)
        draft.save!
      end

      def self.discard(draft : DraftComment) : Nil
        draft.delete!
      end

      def self.discard_all(review : Review, user : User) : Int32
        mine = of(review, user)
        mine.each(&.delete!)
        mine.size
      end
    end
  end
end
