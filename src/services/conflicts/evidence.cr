module Vintage
  module Conflicts
    # Where the target branch's side of a conflict came from: the commits since the two sides parted, and the
    # reviews that landed them.
    class Evidence
      # Commits named for one conflict.
      MOST = 3

      # `review` is set for a commit Vintage landed.
      record Source, sha : String, author : String, at : Time?, summary : String, review : Review? = nil

      # `exact`: these commits wrote the lines. Otherwise they are the ones that changed the file, which is all
      # that can be said of lines that are no longer there.
      record Found, sources : Array(Source), more : Int32, exact : Bool

      NONE = Found.new([] of Source, 0, false)

      @fork : String?

      def initialize(@repository : Repository, @mirror : Git::Mirror, @target : String, head : String)
        @fork = @mirror.merge_base(@target, head)
      end

      # One entry per region of the file, which is called `path` on the target branch.
      def for(path : String, regions : Array(Region)) : Array(Found)
        fork = @fork || return regions.map { NONE }
        blamed = @mirror.blame(@target, path, regions.compact_map(&.main_range)).select { |row| since(fork).includes?(row.sha) }
        touched = nil.as(Array(Source)?)
        found = regions.map do |region|
          rows = region.main_range.try { |from, to| blamed.select { |row| from <= row.line <= to } } || [] of Git::Mirror::Blamed
          if rows.empty?
            touched ||= @mirror.touching(fork, @target, path, 20).map { |commit| Source.new(commit.sha, commit.author, commit.at, commit.subject) }
            shown(touched, false)
          else
            shown(rows.uniq(&.sha).map { |row| Source.new(row.sha, row.author, row.at, row.summary) }, true)
          end
        end
        named(found)
      rescue ex : Git::Error
        Log.warn { "conflicts: the history of #{@repository.full_name} could not be read (#{ex.logged})" }
        regions.map { NONE }
      end

      private def since(fork : String) : Set(String)
        @since ||= @mirror.reached(fork, @target)
      end

      @since : Set(String)?

      private def shown(sources : Array(Source), exact : Bool) : Found
        Found.new(sources.first(MOST), Math.max(sources.size - MOST, 0), exact)
      end

      private def named(found : Array(Found)) : Array(Found)
        reviews = Reviews::Blame.reviews(@repository, found.flat_map(&.sources.map(&.sha)).uniq!)
        found.map { |entry| entry.copy_with(sources: entry.sources.map { |source| source.copy_with(review: reviews[source.sha]?) }) }
      end
    end
  end
end
