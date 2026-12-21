require "html"

module Vintage
  module Search
    # Draws a file's found lines like a diff's context lines, the match marked. Everything from the repository
    # goes through `HTML.escape`; the template prints the result with `| safe`.
    module Html
      # `href` is the address of the file at the searched commit, when there is one: a line's number links to it.
      def self.lines(lines : Array(Line), marker : Regex?, href : String = "") : String
        String.build do |io|
          io << %(<div class="diff found">)
          last = nil
          lines.each do |line|
            io << %(<div class="diff-gap" aria-hidden="true"></div>) if last && line.number > last + 1
            last = line.number
            io << %(<div class="diff-line) << (line.match ? " hit" : "") << %("><span class="n">)
            if href.empty?
              io << line.number
            else
              io << %(<a href=") << href << "#L" << line.number << %(">) << line.number << "</a>"
            end
            io << %(</span><span class="t">)
            text(io, line.text, line.match ? marker : nil)
            io << "</span></div>"
          end
          io << "</div>"
        end
      end

      private def self.text(io : IO, text : String, marker : Regex?) : Nil
        return HTML.escape(text, io) unless marker
        at = 0
        while at <= text.bytesize && (found = marker.match_at_byte_index(text, at))
          start = found.byte_begin(0)
          stop = found.byte_end(0)
          break if stop <= start
          HTML.escape(text.byte_slice(at, start - at), io)
          io << %(<span class="x">)
          HTML.escape(text.byte_slice(start, stop - start), io)
          io << "</span>"
          at = stop
        end
        HTML.escape(text.byte_slice(at), io) if at < text.bytesize
      end
    end
  end
end
