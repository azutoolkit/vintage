module Vintage
  module Semantic
    # Reads the lines of one hunk just far enough to tell comments and whitespace from code. It knows a
    # language's comment markers and nothing else, and when it is unsure it calls a line code.
    class Lexer
      STRING = /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`[^`]*`/

      def initialize(@language : Language)
      end

      # Every added and removed line is a comment or blank, and there is at least one of them.
      def comments_only?(hunk : Diff::Hunk) : Bool
        return false if @language.line.empty? && @language.block.nil?
        changed = false
        each_side(hunk) do |line, comment|
          next if line.kind.context? || line.text.strip.empty?
          return false unless comment
          changed = true
        end
        changed
      end

      # The removed and the added lines are the same code laid out differently. String literals must be equal
      # character for character, and where indentation carries meaning only line ends and blank lines may differ.
      def formatting_only?(hunk : Diff::Hunk) : Bool
        removed = texts(hunk, Diff::Kind::Del)
        added = texts(hunk, Diff::Kind::Add)
        return false if removed.empty? && added.empty?
        if @language.indent
          return removed.map(&.rstrip).reject(&.empty?) == added.map(&.rstrip).reject(&.empty?)
        end
        old_text = removed.join('\n')
        new_text = added.join('\n')
        return false unless old_text.scan(STRING).map(&.[0]) == new_text.scan(STRING).map(&.[0])
        squeeze(old_text) == squeeze(new_text)
      end

      # The added and removed lines that are code: what the keyword and signature rules look at.
      def changed_code(hunk : Diff::Hunk) : Array(String)
        lines = [] of String
        each_side(hunk) do |line, comment|
          lines << line.text unless line.kind.context? || comment || line.text.strip.empty?
        end
        lines
      end

      # Walks the old side (context and removed lines) and then the new side (context and added lines), telling
      # for each line whether it is entirely a comment.
      private def each_side(hunk : Diff::Hunk, & : Diff::Line, Bool ->) : Nil
        {Diff::Kind::Del, Diff::Kind::Add}.each do |kind|
          side = hunk.lines.select { |line| line.kind.context? || line.kind == kind }
          inside = starts_inside?(side)
          side.each do |line|
            comment, inside = comment?(line.text, inside)
            yield line, comment unless line.kind.context? && kind.add?
          end
        end
      end

      # A hunk can begin in the middle of a block comment: then its first block marker is a closing one.
      private def starts_inside?(side : Array(Diff::Line)) : Bool
        return false unless block = @language.block
        side.each do |line|
          close = line.text.index(block[1])
          open = marker(line.text, block[0], 0)
          return true if close && (open.nil? || close < open)
          return false if open
        end
        false
      end

      # Whether `text` is entirely a comment, and whether a block comment is still open after it.
      private def comment?(text : String, inside : Bool) : {Bool, Bool}
        stripped = text.strip
        block = @language.block
        if inside && block
          close = text.index(block[1])
          return {true, true} unless close
          rest = text[(close + block[1].size)..].strip
          return {rest.empty? || line_comment?(rest), false}
        end
        return {true, false} if line_comment?(stripped)
        return {false, false} unless block && stripped.starts_with?(block[0])
        close = stripped.index(block[1], block[0].size)
        return {true, true} unless close
        rest = stripped[(close + block[1].size)..].strip
        {rest.empty? || line_comment?(rest), false}
      end

      private def line_comment?(stripped : String) : Bool
        @language.line.any? { |token| stripped.starts_with?(token) }
      end

      # The first `token` in `text` at or after `from` that is not inside a string literal.
      private def marker(text : String, token : String, from : Int32) : Int32?
        at = from
        while found = text.index(token, at)
          before = text[0, found]
          return found if before.count('"').even? && before.count('\'').even? && before.count('`').even?
          at = found + token.size
        end
        nil
      end

      private def texts(hunk : Diff::Hunk, kind : Diff::Kind) : Array(String)
        hunk.lines.compact_map { |line| line.kind == kind ? line.text : nil }
      end

      # Removes the whitespace that cannot matter: all of it next to punctuation, and all but one space between
      # two words.
      private def squeeze(text : String) : String
        text.gsub(/\s+/, " ").gsub(/ ?([^\w\s]) ?/, "\\1").strip
      end
    end
  end
end
