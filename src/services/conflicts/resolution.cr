module Vintage
  module Conflicts
    # A reading with the answers a person gave: the files they make.
    class Resolution
      getter answers : Hash(String, Answer)

      def initialize(@repository : Repository, @reading : Reading, @answers)
      end

      def undecided : Int32
        @reading.regions.size - answers.size
      end

      # Every conflict is here and has an answer.
      def done? : Bool
        @reading.whole? && undecided == 0
      end

      def typed? : Bool
        answers.each_value.any?(&.edit?)
      end

      # The files whose every region is decided.
      def decided : Array(Reading::File)
        @reading.files.select { |file| !file.keys.empty? && file.keys.all? { |key| answers.has_key?(key) } }
      end

      # What Git merged, with the decided files as they were decided. Nothing else of the tree can differ from it.
      def tree : String
        texts = decided.to_h { |file| {file.merged.path, text(file)} }
        Git::Mirror.for(@repository).rewrite(@reading.tree, texts)
      end

      # What the decided files change on the target branch.
      def changes : Array(Diff::FileChange)
        files = decided
        return [] of Diff::FileChange if files.empty?
        mirror, built = Git::Mirror.for(@repository), tree
        paths = files.flat_map { |file| [file.merged.path, file.there] }.uniq!
        listing = mirror.diff_listing(@reading.target, built, paths)
        patch = begin
          mirror.diff_patch(@reading.target, built, paths)
        rescue Git::TooLarge
          nil
        end
        Diff::Parser.parse(listing, patch)
      end

      private def text(file : Reading::File) : String
        keys = file.keys.each
        file.merged.parts.join { |part| part.is_a?(Region) ? answers[keys.next.as(String)].lines(part) : part }
      end
    end
  end
end
