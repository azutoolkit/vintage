module Vintage
  module Reviews
    # The lines a claim points at outside the diff, read from Git at the revision's commit, so the reader can
    # look at what the author says is affected without leaving the review. Vintage does not look for callers
    # itself: this shows only what a claim names.
    module Peek
      # Lines shown before and after the one the claim points at.
      AROUND = 3
      # A line longer than this is cut: a minified file must not fill the page.
      WIDTH = 400

      # `path` is the file as Git knows it, `anchor` the changed file it belongs under (nil when the revision
      # does not change the file), `lines` each line with its number.
      record Found, position : Int32, path : String, line : Int32, anchor : String?, lines : Array({Int32, String})

      # One entry per claim that points at a line outside the diff of `files` and whose file can be read.
      def self.for(repository : Repository, revision : Revision, claims : Array(Claims::Checked),
                   files : Array(Workspace::Shown)) : Array(Found)
        sha = revision.head_sha
        found = [] of Found
        return found unless sha && revision.ready?
        mirror = Git::Mirror.for(repository)
        texts = {} of String => Array(String)?
        claims.each do |checked|
          claim = checked.claim
          line = claim.line
          given = claim.path
          next unless checked.anchor.nil? && line && given && line > 0
          file = changed(given, files)
          path = file.try(&.change.path) || given
          lines = texts.fetch(path) { texts[path] = read(mirror, sha, path) } || next
          next if line > lines.size
          first = Math.max(1, line - AROUND)
          last = Math.min(lines.size, line + AROUND)
          shown = (first..last).map { |number| {number, lines[number - 1][0, WIDTH]} }
          found << Found.new(claim.position, path, line, file.try(&.anchor), shown)
        end
        found
      end

      # The changed file a claim's path names: the path itself, or the one file that ends with it.
      private def self.changed(given : String, files : Array(Workspace::Shown)) : Workspace::Shown?
        matches = files.select { |shown| shown.change.path == given }
        matches = files.select { |shown| shown.change.path.ends_with?("/#{given}") } if matches.empty?
        matches.size == 1 ? matches.first : nil
      end

      private def self.read(mirror : Git::Mirror, sha : String, path : String) : Array(String)?
        text = mirror.file(sha, path) || return
        return unless text.valid_encoding? && !text.includes?('\0')
        text.lines
      rescue Git::Error
        nil
      end
    end
  end
end
