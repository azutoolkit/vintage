module Vintage
  module Revisions
    # What changed between two revisions of one review: the difference between their head commits, limited to
    # the files either revision touches. Limiting it keeps unrelated work out when the author rebased; a file
    # the review touches that also changed on the target branch still shows that change, and `base_moved`
    # lets the page say so.
    class Compare
      # With more paths than this the comparison is not limited to them.
      MAX_PATHS = 2_000

      record Result, files : Array(Diff::FileChange), base_moved : Bool, truncated : Bool

      def between(repository : Repository, from : Revision, to : Revision) : Result
        from_head = from.head_sha || raise ArgumentError.new("#{from.label} has not been read")
        to_head = to.head_sha || raise ArgumentError.new("#{to.label} has not been read")
        moved = from.base_sha != to.base_sha
        paths = RevisionFile.where(revision_id: [from.id.not_nil!, to.id.not_nil!]).all
          .flat_map { |file| [file.path, file.old_path].compact }.uniq!
        return Result.new([] of Diff::FileChange, moved, false) if paths.empty? || from_head == to_head
        paths.clear if paths.size > MAX_PATHS

        mirror = Git::Mirror.for(repository)
        listing = mirror.diff_listing(from_head, to_head, paths)
        patch = begin
          mirror.diff_patch(from_head, to_head, paths)
        rescue Git::TooLarge
          nil
        end
        Result.new(Diff::Parser.parse(listing, patch), moved, patch.nil?)
      end
    end
  end
end
