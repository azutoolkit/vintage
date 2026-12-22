module Vintage
  module Conflicts
    # Everything the conflicts page says about a review: each file that does not merge, its regions and where the
    # target branch's side came from. Worked out from Git when it is asked for, so it is never about older commits.
    class Reading
      # Regions shown on one page; a file that would go past it is only named.
      MOST = 100

      # `evidence` and `keys` have one entry per region: a key stays the same as long as the region's three texts do.
      # `there` is what the file is called on the target branch.
      record File, merged : Merged, evidence : Array(Evidence::Found), there : String, keys : Array(String)

      getter files : Array(File) = [] of File
      # Files that conflict and the viewer may not see.
      getter hidden : Int32 = 0
      # Why there is nothing to show, when that is not because the change merges.
      getter problem : String = ""
      getter revision : Revision?
      # The commits that were merged, and the tree of what Git could merge; empty when it did not get that far.
      getter head : String = ""
      getter target : String = ""
      getter tree : String = ""

      # `visibility` is the viewer's own; what they see of their own review is widened here.
      def initialize(@review : Review, @repository : Repository, visibility : Repositories::Visibility)
        @visibility = visibility.on(@review)
        @revision = revision = @review.open? ? Landing::Queue.target(@review) : nil
        read(revision)
      end

      # Nothing stands between the change and its target branch.
      def clean? : Bool
        files.empty? && hidden == 0 && problem.empty?
      end

      # Every region by its key, with the path of its file.
      def regions : Hash(String, {String, Region})
        files.each_with_object({} of String => {String, Region}) do |file, found|
          file.keys.each_with_index { |key, index| found[key] = {file.merged.path, file.merged.regions[index]} }
        end
      end

      # Whether every file that conflicts is here with its lines.
      def whole? : Bool
        problem.empty? && hidden == 0 && !files.empty? && files.all?(&.merged.refusal.empty?)
      end

      private def read(revision : Revision?) : Nil
        return @problem = "This review is #{@review.status}." unless @review.open?
        head = revision.try(&.head_sha) || return @problem = "Vintage has not read this change yet."
        mirror = Git::Mirror.for(@repository)
        target = mirror.branch(@review.base_ref) || return @problem = "The branch #{@review.base_ref} is gone."
        changed = RevisionFile.where(revision_id: revision.not_nil!.id.not_nil!).all
        found = mirror.conflicted(target, head)
        @head, @target, @tree = head, target, found.tree
        shown, kept = found.files.partition { |file| seen?(file.path, changed) }
        @hidden = kept.size
        evidence = Evidence.new(@repository, mirror, target, head) unless shown.empty?
        left = MOST
        shown.each do |file|
          merged = Merged.read(mirror, file)
          left -= merged.regions.size
          merged = Merged.new(file.path, refusal: "It has more conflicts than this page shows.") if left < 0
          there = there(file.path, changed)
          @files << File.new(merged, evidence.not_nil!.for(there, merged.regions), there, keys(merged))
        end
      rescue ex : Git::Error
        Log.warn { "conflicts: #{@review.label} of #{@repository.full_name} could not be read (#{ex.logged})" }
        @files.clear
        @problem = "Git could not read these conflicts. Try again in a moment."
      end

      private def keys(merged : Merged) : Array(String)
        seen = Hash(String, Int32).new(0)
        merged.regions.map do |region|
          digest = Digest::SHA256.hexdigest({merged.path, region.before, region.main, region.change}.to_json)[0, 20]
          "#{digest}-#{seen[digest] += 1}"
        end
      end

      # What the file is called on the target branch: its old name when the change renamed it.
      private def there(path : String, changed : Array(RevisionFile)) : String
        changed.find { |file| file.path == path && file.change == Diff::Change::RENAMED }.try(&.old_path) || path
      end

      # A file is seen when all its names are. One the change does not list was renamed on the target branch, and
      # which of the change's files it is cannot be told: it is shown only to someone who sees them all.
      private def seen?(path : String, changed : Array(RevisionFile)) : Bool
        return true if @visibility.everything?
        return false unless @visibility.visible?(@repository, path)
        if file = changed.find { |row| row.path == path }
          @visibility.visible?(@repository, file.path, file.old_path)
        else
          changed.all? { |row| @visibility.visible?(@repository, row.path, row.old_path) }
        end
      end
    end
  end
end
