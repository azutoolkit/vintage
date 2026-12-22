module Vintage
  module Conflicts
    # What a person has decided so far about the conflicts of a review. Answers are kept by the key of their region, so
    # they outlive a move of either branch exactly as long as the texts they were given for.
    module Draft
      def self.find(review : Review, user : User) : ConflictResolution?
        ConflictResolution.find_by(review_id: review.id.not_nil!, user_id: user.id.not_nil!, commit_sha: "")
      end

      # The answers in `draft` that are about a region of `reading`.
      def self.answers(draft : ConflictResolution?, reading : Reading) : Hash(String, Answer)
        return {} of String => Answer unless draft
        known = reading.regions
        Hash(String, Answer).from_json(draft.answers).select { |key, _| known.has_key?(key) }
      end

      # Keeps what a form gave: `given` is a choice and a text by key. A region it does not name keeps its answer; keys
      # that are no region of `reading` are dropped. Returns whether anything changed.
      def self.save(review : Review, user : User, reading : Reading, given : Hash(String, {String, String})) : Bool
        kept = answers(find(review, user), reading)
        decided = kept.dup
        reading.regions.each do |key, (_, region)|
          choice, text = given[key]? || next
          Answer.from(region, choice, text).try { |answer| decided[key] = answer }
        end
        return false if decided == kept
        now = Time.utc
        VintageDB.insert.into(:conflict_resolutions)
          .values(review_id: review.id.not_nil!, user_id: user.id.not_nil!, name: user.handle.lchop('@'), answers: decided.to_json,
            typed: false, commit_sha: "", created_at: now, updated_at: now)
          .on_conflict(:review_id, :user_id, :commit_sha)
          .do_update(:answers, :updated_at)
          .commit
        true
      end

      # Whether `user` wrote lines of `review` while resolving it, in any of its revisions.
      def self.typed_by?(review : Review, user : User) : Bool
        ConflictResolution.where(review_id: review.id.not_nil!, user_id: user.id.not_nil!, typed: true).exists?
      end

      def self.typed?(review : Review) : Bool
        ConflictResolution.where(review_id: review.id.not_nil!, typed: true).exists?
      end

      # Who resolved which commit of `review`, in a sentence, by commit.
      def self.resolved(review : Review) : Hash(String, String)
        ConflictResolution.where(review_id: review.id.not_nil!).all.reject(&.commit_sha.empty?).to_h do |row|
          {row.commit_sha, "Conflicts resolved by #{row.name}: #{summary(Hash(String, Answer).from_json(row.answers).values, review.base_ref)}"}
        end
      end

      # "2 from main, 1 edited".
      def self.summary(answers : Array(Answer), target : String) : String
        counts = answers.map(&.choice).tally
        both = counts.fetch(Answer::MAIN_FIRST, 0) + counts.fetch(Answer::CHANGE_FIRST, 0)
        [{counts.fetch(Answer::MAIN, 0), "from #{target}"}, {counts.fetch(Answer::CHANGE, 0), "from the change"},
         {both, "with both sides"}, {counts.fetch(Answer::EDIT, 0), "edited"}]
          .select { |count, _| count > 0 }.map { |count, words| "#{count} #{words}" }.join(", ")
      end
    end
  end
end
