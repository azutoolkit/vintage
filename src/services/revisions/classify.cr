module Vintage
  module Revisions
    # Sums the classifier's result up for a revision: its risk, its tags, one line that says why, and how many
    # hunks carry the highest risk (the ones the review page steps through).
    module Classify
      record Summary, risk : Semantic::Risk, tags : Array(String), note : String, risky_hunks : Int32

      def self.summary(files : Array(Diff::FileChange), results : Array(Semantic::Classifier::Result)) : Summary
        return Summary.new(Semantic::Risk::Low, [] of String, "No files changed", 0) if results.empty?
        risk = results.max_of(&.risk)
        tags = Semantic::Tag.sorted(results.flat_map(&.tags))
        top = results.each_index.select { |index| results[index].risk == risk }.to_a
        Summary.new(risk, tags, note(files, results, top, risk), risky_hunks(results, risk))
      end

      # How many hunks of `results` are at `risk`: none when everything is mechanical.
      def self.risky_hunks(results : Array(Semantic::Classifier::Result), risk : Semantic::Risk) : Int32
        return 0 if risk.low?
        results.sum { |result| result.hunks.count { |hunk| !hunk.tags.empty? && Semantic::Tag.risk(hunk.tags) == risk } }
      end

      # Writes the classifier's result onto a revision that is about to be saved.
      def self.apply(revision : Revision, summary : Summary) : Nil
        revision.risk = summary.risk.key
        revision.tags = Semantic::Tag.join(summary.tags)
        revision.note = summary.note
        revision.risky_hunks = summary.risky_hunks
        revision.classified = Semantic::VERSION
      end

      # Classifies a stored revision again when an older version of the rules, or none, wrote its tags.
      def self.refresh(revision : Revision) : Nil
        return unless revision.ready? && revision.classified < Semantic::VERSION
        records = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all
        changes = records.map(&.to_change)
        results = Semantic::Classifier.classify(changes)
        summary = summary(changes, results)
        VintageDB.transaction do
          records.each_with_index do |record, index|
            record.classified(results[index])
            record.save!
          end
          # Not `save!`: reading a revision is not a change to it, so `updated_at` stays.
          Revision.where(id: revision.id.not_nil!).update_all(risk: summary.risk.key, tags: Semantic::Tag.join(summary.tags),
            note: summary.note, risky_hunks: summary.risky_hunks, classified: Semantic::VERSION, intent_checked: 0)
        end
        apply(revision, summary)
        # The tags changed, so what goes beyond the review's words may have too.
        revision.intent_checked = 0
      end

      private def self.note(files : Array(Diff::FileChange), results : Array(Semantic::Classifier::Result),
                            top : Array(Int32), risk : Semantic::Risk) : String
        if risk.low?
          label = results.flat_map(&.tags).uniq.size == 1 ? Semantic::Tag.label(results.first.tags.first) : "Mechanical"
          return "#{label} · #{count(results.size)}"
        end
        # Named after the file with the most changed lines among the riskiest.
        first = top.max_by { |index| files[index].additions + files[index].deletions }
        what = case results[first].tags.first?
               when Semantic::Tag::SECURITY then "Security-sensitive change in"
               when Semantic::Tag::CONTRACT then "Contract changed in"
               when Semantic::Tag::WEAKENED then "Tests weakened in"
               when Semantic::Tag::API      then "Public API changed in"
               else                              "Logic changed in"
               end
        more = top.size > 1 ? " and #{count(top.size - 1, "more ")}" : ""
        "#{what} #{File.basename(files[first].path)}#{more}"
      end

      private def self.count(files : Int32, word : String = "") : String
        "#{files} #{word}#{files == 1 ? "file" : "files"}"
      end
    end
  end
end
