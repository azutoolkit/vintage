module Vintage
  module Threads
    # Moves threads to a new revision. A thread about a line follows that line through the difference between
    # the revision it is on and the new one; when the line was rewritten or removed the thread stays where it
    # was and is marked outdated. Threads about the whole change need no moving.
    class Reanchor
      def run(review : Review, revision : Revision, repository : Repository) : Int32
        return 0 unless revision.ready?
        threads = ReviewThread.where(review_id: review.id.not_nil!, outdated: false).all
          .select { |thread| thread.about_a_line? && thread.revision_id != revision.id }
        return 0 if threads.empty?

        earlier = Revision.where(id: threads.map(&.revision_id).uniq).all.index_by(&.id.not_nil!)
        files = RevisionFile.where(revision_id: revision.id.not_nil!).all.index_by(&.path)
        mirror = Git::Mirror.for(repository)
        moved = 0
        threads.group_by(&.revision_id).each do |from_id, group|
          from = earlier[from_id]?
          next unless from && from.ready? && from.number < revision.number
          group.group_by(&.side).each do |side, same_side|
            # The new revision's own paths are named too, so a file it renamed is seen as a rename.
            paths = same_side.compact_map(&.path) + files.keys.first(Revisions::Compare::MAX_PATHS)
            changes = between(mirror, from, revision, side, paths.uniq)
            same_side.each { |thread| moved += 1 if move(thread, revision, changes, files) }
          end
        rescue ex : Git::Error | Diff::ParseError
          Log.warn { "Threads of #{review.label} stay on #{from.try(&.label)}: #{ex.message}" }
        end
        moved
      end

      # What changed in `paths` between the two revisions: between their heads for lines the change leaves,
      # between their bases for lines it removes.
      private def between(mirror : Git::Mirror, from : Revision, to : Revision, side : String, paths : Array(String)) : Array(Diff::FileChange)
        old = side == ReviewThread::OLD_SIDE ? from.base_sha : from.head_sha
        new = side == ReviewThread::OLD_SIDE ? to.base_sha : to.head_sha
        return [] of Diff::FileChange if old.nil? || new.nil? || old == new || paths.empty?
        Diff::Parser.parse(mirror.diff_listing(old, new, paths), mirror.diff_patch(old, new, paths))
      end

      private def move(thread : ReviewThread, revision : Revision, changes : Array(Diff::FileChange),
                       files : Hash(String, RevisionFile)) : Bool
        path = thread.path.not_nil!
        line = thread.line.not_nil!
        if change = changes.find { |found| (found.old_path || found.path) == path }
          if change.change == Diff::Change::DELETED || (change.hunks.empty? && change.additions + change.deletions > 0)
            return outdate(thread)
          end
          path = change.path
          line = Anchor.follow(change.hunks, line) || return outdate(thread)
        end
        # A removed line only makes sense while the new revision still removes it.
        if thread.side == ReviewThread::OLD_SIDE
          still = files[path]?.try { |file| Anchor.row(file.to_change.hunks, thread.side, line) }
          return outdate(thread) unless still
        end
        thread.revision_id = revision.id.not_nil!
        thread.path = path
        thread.line = line
        thread.save!
        true
      end

      private def outdate(thread : ReviewThread) : Bool
        thread.outdated = true
        thread.save!
        false
      end
    end
  end
end
