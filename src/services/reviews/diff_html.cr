require "html"

module Vintage
  module Reviews
    # Draws a file's hunks as HTML. A large diff is tens of thousands of rows, which the template engine is
    # too slow for, so this is the one place that writes markup by hand. Everything that comes from a
    # repository (code, section names) goes through `HTML.escape`; the templates print the result with `| safe`.
    module DiffHtml
      # Numbers the hunks a reader steps through (`]` and `[`): those at `level`, the page's highest risk.
      class Stepper
        getter level : Semantic::Risk
        getter total : Int32
        getter seen : Int32 = 0

        def initialize(@level : Semantic::Risk, @total : Int32)
        end

        def self.counts?(hunk : Diff::Hunk, level : Semantic::Risk) : Bool
          !hunk.tags.empty? && Semantic::Tag.risk(hunk.tags) == level
        end

        # The hunk's number among the ones stepped through, nil when it is not one of them.
        def take(hunk : Diff::Hunk) : Int32?
          return nil unless total > 0 && Stepper.counts?(hunk, level)
          @seen += 1
        end

        def word : String
          level.high? ? "Risky hunk" : "Logic hunk"
        end
      end

      # `anchor` prefixes the id of every row: `<anchor>-L<old line>` and `<anchor>-R<new line>`.
      def self.hunks(hunks : Array(Diff::Hunk), anchor : String, stepper : Stepper? = nil) : String
        String.build do |io|
          hunks.each { |hunk| hunk(io, hunk, anchor, stepper) }
        end
      end

      # How many rows `hunks` draws.
      def self.rows(hunks : Array(Diff::Hunk)) : Int32
        hunks.sum { |hunk| hunk.lines.size + 1 }
      end

      private def self.hunk(io : IO, hunk : Diff::Hunk, anchor : String, stepper : Stepper?) : Nil
        step = stepper.try(&.take(hunk))
        io << %(<div class="hunk-head")
        io << %( id="risk-) << step << %(" data-risk tabindex="-1") if step
        io << %(><span class="mono muted">) << range(hunk) << "</span>"
        unless hunk.section.empty?
          io << %(<span class="mono faint section">)
          HTML.escape(hunk.section, io)
          io << "</span>"
        end
        tags(io, hunk)
        step(io, stepper, step) if stepper && step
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

      # What the classifier found, except plain logic, which is what a hunk is unless something says otherwise.
      private def self.tags(io : IO, hunk : Diff::Hunk) : Nil
        hunk.tags.each do |tag|
          next if tag == Semantic::Tag::LOGIC
          io << %(<span class="chip) << (Semantic::Tag.risk(tag).high? ? " hi" : " quiet") << %(">)
          io << Semantic::Tag.label(tag) << "</span>"
        end
      end

      # "Risky hunk 2 of 3" with links to the one before and after; the page works without JavaScript.
      private def self.step(io : IO, stepper : Stepper, step : Int32) : Nil
        word = stepper.word
        io << %(<span class="hunk-step"><span class="muted">) << word << " " << step << " of " << stepper.total << "</span>"
        if step > 1
          io << %(<a class="kbd" href="#risk-) << (step - 1) << %(" aria-label="Previous ) << word.downcase << %(">[</a>)
        end
        if step < stepper.total
          io << %(<a class="kbd" href="#risk-) << (step + 1) << %(" aria-label="Next ) << word.downcase << %(">]</a>)
        end
        io << "</span>"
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
