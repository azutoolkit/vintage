module Vintage
  module Reviews
    # Who last changed the lines a revision changes: the blame of one file at the revision's base commit, for
    # the lines its drawn hunks cover. Added lines are the change's own and have no entry.
    module Blame
      # Most lines blamed for one page.
      MAX_LINES = 2_000
      KEEP      = 1.hour

      # What the page draws beside an old line. `review` and `href` are set for a commit Vintage landed.
      record Line, sha : String, author : String, at : Time?, summary : String, review : String = "", href : String = ""

      # `lines` by old line number; `refusal` says why there are none.
      record Result, lines : Hash(Int32, Line), refusal : String = ""

      # Whether `change` has old lines to blame at all.
      def self.offered?(change : Diff::FileChange) : Bool
        !change.binary && !change.too_large && change.change != Diff::Change::ADDED && change.hunks.any? { |hunk| hunk.old_count > 0 }
      end

      # The caller has checked that the viewer sees the file (`Repositories::Visibility`).
      def self.of(organization : Organization, repository : Repository, revision : Revision, change : Diff::FileChange) : Result
        none = {} of Int32 => Line
        base = revision.base_sha
        return Result.new(none, "There are no earlier lines to blame in this file.") unless base && offered?(change)
        ranges = change.hunks.select { |hunk| hunk.old_count > 0 }.map { |hunk| {hunk.old_start, hunk.old_start + hunk.old_count - 1} }
        total = ranges.sum { |from, to| to - from + 1 }
        return Result.new(none, "Blame covers at most #{MAX_LINES} lines; this file's change touches #{total}.") if total > MAX_LINES

        path = change.old_path || change.path
        blamed = Git::Mirror.for(repository).blame(base, path, ranges)
        return Result.new(none, "Git could not blame this file.") if blamed.empty?
        landed = landed(organization, repository, blamed.map(&.sha).uniq!)
        Result.new(blamed.to_h do |row|
          found = landed[row.sha]?
          {row.line, Line.new(row.sha, row.author, row.at, row.summary, found.try(&.[0]) || "", found.try(&.[1]) || "")}
        end)
      rescue ex : Git::Error
        Log.warn { "Blame failed: #{ex.message}" }
        Result.new({} of Int32 => Line, "Git could not blame this file.")
      end

      # The review that landed each of `shas`, as its label and address.
      private def self.landed(organization : Organization, repository : Repository, shas : Array(String)) : Hash(String, {String, String})
        reviews(repository, shas).transform_values { |review| {review.label, "/#{organization.slug}/reviews/#{review.number}"} }
      end

      # The review that landed each of `shas` on the repository's default branch.
      def self.reviews(repository : Repository, shas : Array(String)) : Hash(String, Review)
        found = {} of String => Review
        return found if shas.empty?
        entries = LandingEntry.where(repository_id: repository.id.not_nil!, landed_sha: shas).all
        reviews = entries.empty? ? {} of Int64 => Review : Review.where(id: entries.map(&.review_id).uniq!).all.index_by(&.id.not_nil!)
        entries.each do |entry|
          sha = entry.landed_sha || next
          found[sha] = reviews[entry.review_id]? || next
        end
        found
      end
    end
  end
end
