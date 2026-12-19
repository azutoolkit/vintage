require "html"

module Vintage
  module Reviews
    # Draws a file's hunks as HTML. A large diff is tens of thousands of rows, which the template engine is
    # too slow for, so this is the one place that writes markup by hand. Everything that comes from a
    # repository (code, section names) goes through `HTML.escape`; the templates print the result with `| safe`.
    module DiffHtml
      # `anchor` prefixes the id of every row: `<anchor>-L<old line>` and `<anchor>-R<new line>`.
      def self.hunks(hunks : Array(Diff::Hunk), anchor : String) : String
        String.build do |io|
          hunks.each { |hunk| hunk(io, hunk, anchor) }
        end
      end

      # How many rows `hunks` draws.
      def self.rows(hunks : Array(Diff::Hunk)) : Int32
        hunks.sum { |hunk| hunk.lines.size + 1 }
      end

      private def self.hunk(io : IO, hunk : Diff::Hunk, anchor : String) : Nil
        io << %(<div class="hunk-head"><span class="mono muted">) << range(hunk) << "</span>"
        unless hunk.section.empty?
          io << %(<span class="mono faint">)
          HTML.escape(hunk.section, io)
          io << "</span>"
        end
        io << %(</div><div class="diff">)
        hunk.lines.each { |line| line(io, line, anchor) }
        io << "</div>"
      end

      private def self.line(io : IO, line : Diff::Line, anchor : String) : Nil
        case line.kind
        in .add?
          io << %(<div class="diff-line add" id=") << anchor << "-R" << line.new_no << %(">)
        in .del?
          io << %(<div class="diff-line del" id=") << anchor << "-L" << line.old_no << %(">)
        in .context?
          io << %(<div class="diff-line" id=") << anchor << "-R" << line.new_no << %(">)
        in .no_newline?
          io << %(<div class="diff-line note">)
        end
        io << %(<span class="n">) << line.old_no << %(</span><span class="n">) << line.new_no << %(</span><span class="s">)
        io << sign(line.kind) << %(</span><span class="t">)
        HTML.escape(line.text, io)
        io << "</span></div>"
      end

      private def self.sign(kind : Diff::Kind) : String
        case kind
        in .add?        then "+"
        in .del?        then "-"
        in .context?    then ""
        in .no_newline? then ""
        end
      end

      # "Lines 84 to 91" of the new file; of the old one when the hunk only removes.
      private def self.range(hunk : Diff::Hunk) : String
        start, count = hunk.new_count > 0 ? {hunk.new_start, hunk.new_count} : {hunk.old_start, hunk.old_count}
        count <= 1 ? "Line #{start}" : "Lines #{start}–#{start + count - 1}"
      end
    end
  end
end
