module Vintage
  module Diff
    # Git's output could not be read as a diff. This is a defect or a Git that answers in a form Vintage does
    # not know; the revision is marked failed instead of showing a wrong diff.
    class ParseError < Exception
    end

    # Turns Git's answer into `FileChange`s. Paths and counts come from the NUL-separated listing
    # (`git diff --raw --numstat -z`), where no path needs quoting or guessing; the patch supplies the hunks.
    # The n-th `diff --git` block of the patch belongs to the n-th listed file.
    module Parser
      # A file with more changed lines than this is listed without its hunks.
      MAX_FILE_LINES = 3_000
      # A longer line is cut (minified files); the cut is marked.
      MAX_LINE_BYTES = 2_000
      CUT            = " […]"
      HUNK           = /\A@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)\z/

      record Entry, path : String, old_path : String?, change : String, additions : Int32, deletions : Int32, binary : Bool

      def self.parse(listing : String, patch : String) : Array(FileChange)
        entries = listing(listing)
        blocks = blocks(patch)
        unless blocks.size == entries.size
          raise ParseError.new("Git listed #{entries.size} files and printed #{blocks.size} patches")
        end
        entries.map_with_index { |entry, index| file(entry, hunks(blocks[index]), too_large: false) }
      end

      # Without a patch (it was too large to read), every file is listed without its lines.
      def self.parse(listing : String, patch : Nil) : Array(FileChange)
        listing(listing).map { |entry| file(entry, [] of Hunk, too_large: !entry.binary) }
      end

      # The files of `git diff --raw --numstat -z`: first one raw record per file, then one numstat record per file.
      def self.listing(text : String) : Array(Entry)
        tokens = text.split('\0')
        tokens.pop if tokens.last?.try(&.empty?)
        raw = [] of {String, String?, String}
        index = 0
        while index < tokens.size && tokens[index].starts_with?(':')
          status = tokens[index].split(' ').last? || raise ParseError.new("A raw record has no status")
          letter = status[0]? || raise ParseError.new("A raw record has an empty status")
          if letter.in?('R', 'C')
            old_path = tokens[index + 1]? || raise ParseError.new("A rename has no source path")
            path = tokens[index + 2]? || raise ParseError.new("A rename has no target path")
            raw << {path, old_path, Change.from_status(letter)}
            index += 3
          else
            path = tokens[index + 1]? || raise ParseError.new("A raw record has no path")
            raw << {path, nil, Change.from_status(letter)}
            index += 2
          end
        end

        raw.map do |path, old_path, change|
          counts = tokens[index]? || raise ParseError.new("The listing has fewer counts than files")
          parts = counts.split('\t', 3)
          raise ParseError.new("A count record is malformed") unless parts.size == 3
          # A renamed file's record ends after the second tab; its two paths follow as records of their own.
          index += parts[2].empty? ? 3 : 1
          binary = parts[0] == "-"
          Entry.new(clean(path), old_path.try { |old| clean(old) }, change, parts[0].to_i? || 0, parts[1].to_i? || 0, binary)
        end
      end

      # The patch cut into one block of lines per file.
      def self.blocks(patch : String) : Array(Array(String))
        blocks = [] of Array(String)
        lines = patch.split('\n')
        lines.pop if lines.last?.try(&.empty?)
        index = 0
        while index < lines.size
          line = lines[index]
          unless line.starts_with?("diff --git ")
            raise ParseError.new("Expected the start of a file's patch") if blocks.empty?
            index += 1
            next
          end
          block = [line]
          index += 1
          # Header lines, up to the first hunk or the next file.
          while index < lines.size && !lines[index].starts_with?("@@ ") && !lines[index].starts_with?("diff --git ")
            block << lines[index]
            index += 1
          end
          # Hunks are consumed by their own line counts, so a changed line that happens to read
          # "diff --git ..." can never be taken for the next file.
          while index < lines.size && (match = HUNK.match(lines[index]))
            block << lines[index]
            index += 1
            old_left = match[2]?.try(&.to_i) || 1
            new_left = match[4]?.try(&.to_i) || 1
            while index < lines.size && (old_left > 0 || new_left > 0 || lines[index].starts_with?('\\'))
              body = lines[index]
              case body[0]?
              when '+'  then new_left -= 1
              when '-'  then old_left -= 1
              when '\\' then nil
              else
                old_left -= 1
                new_left -= 1
              end
              block << body
              index += 1
            end
          end
          blocks << block
        end
        blocks
      end

      def self.hunks(block : Array(String)) : Array(Hunk)
        hunks = [] of Hunk
        index = block.index(&.starts_with?("@@ ")) || return hunks
        while index < block.size
          match = HUNK.match(block[index]) || raise ParseError.new("Expected a hunk header")
          index += 1
          signed = [] of {Kind, String}
          while index < block.size && !block[index].starts_with?("@@ ")
            signed << signed_line(block[index])
            index += 1
          end
          old_start = match[1].to_i
          new_start = match[3].to_i
          hunks << Hunk.new(old_start, match[2]?.try(&.to_i) || 1, new_start, match[4]?.try(&.to_i) || 1,
            clean(match[5]), Hunk.number(signed, old_start, new_start))
        end
        hunks
      end

      private def self.signed_line(line : String) : {Kind, String}
        case line[0]?
        when '+'  then {Kind::Add, text(line)}
        when '-'  then {Kind::Del, text(line)}
        when '\\' then {Kind::NoNewline, "No newline at end of file"}
        else           {Kind::Context, text(line)}
        end
      end

      private def self.text(line : String) : String
        body = clean(line.empty? ? "" : line[1..])
        body = body.rchop('\r')
        return body if body.bytesize <= MAX_LINE_BYTES
        body.byte_slice(0, MAX_LINE_BYTES).scrub("") + CUT
      end

      # Valid UTF-8 without NUL: what the database and the page accept.
      private def self.clean(text : String) : String
        text = text.scrub unless text.valid_encoding?
        text.includes?('\0') ? text.delete('\0') : text
      end

      private def self.file(entry : Entry, hunks : Array(Hunk), too_large : Bool) : FileChange
        changed = hunks.sum { |hunk| hunk.additions + hunk.deletions }
        if changed > MAX_FILE_LINES
          hunks = [] of Hunk
          too_large = true
        end
        FileChange.new(entry.path, entry.old_path, entry.change, entry.additions, entry.deletions, entry.binary, too_large, hunks)
      end
    end
  end
end
