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

      # The blame column: who last changed each old line. A run of lines from one commit names it once.
      class Gutter
        @last : String? = nil

        def initialize(@lines : Hash(Int32, Blame::Line), @now : Time = Azu::Clock.now)
        end

        # A new hunk starts a new run: its first line always names its commit.
        def reset : Nil
          @last = nil
        end

        def cell(io : IO, old_no : Int32?) : Nil
          line = old_no.try { |number| @lines[number]? }
          unless line
            io << %(<span class="b"></span>)
            return
          end
          if line.sha == @last
            io << %(<span class="b same"></span>)
            return
          end
          @last = line.sha
          io << %(<span class="b" title=")
          HTML.escape(line.summary, io)
          io << %(">)
          if line.href.empty?
            io << %(<span class="mono">) << line.sha[0, 7] << "</span>"
          else
            io << %(<a class="mono" href=") << line.href << %(">)
            HTML.escape(line.review, io)
            io << "</a>"
          end
          io << %(<span class="who">)
          HTML.escape(line.author, io)
          io << %(</span><span class="faint">) << Glance.ago(line.at, @now) << "</span></span>"
        end
      end

      # `anchor` prefixes the id of every row: `<anchor>-L<old line>` and `<anchor>-R<new line>`.
      # `language` colours the code (`Syntax.language(path)`); without one the lines are shown as they are.
      # `split` draws old beside new; `blame` adds a column naming who last changed each old line. `claims` are what
      # the author says about lines of the new file, by line: each is said above the line it names.
      def self.hunks(hunks : Array(Diff::Hunk), anchor : String, stepper : Stepper? = nil,
                     language : Syntax::Language? = nil, split : Bool = false,
                     blame : Hash(Int32, Blame::Line)? = nil, claims : Hash(Int32, Array(String))? = nil) : String
        gutter = blame.try { |lines| Gutter.new(lines) }
        String.build do |io|
          hunks.each { |hunk| hunk(io, hunk, anchor, stepper, language, split, gutter, claims) }
        end
      end

      # How many rows `hunks` draws.
      def self.rows(hunks : Array(Diff::Hunk)) : Int32
        hunks.sum { |hunk| hunk.lines.size + 1 }
      end

      # Lines of a file as it is at the revision's commit, drawn like context lines: for code a claim points at
      # outside the diff (`Peek`). `marked` is the line pointed at; ids are `<anchor>-R<line>`.
      def self.context(lines : Array({Int32, String}), anchor : String, marked : Int32, language : Syntax::Language? = nil) : String
        String.build do |io|
          io << %(<div class="diff">)
          lines.each do |number, text|
            io << %(<div class="diff-line) << (number == marked ? " at" : "") << %(" id=") << anchor << "-R" << number << %(">)
            io << %(<span class="n"></span><span class="n">) << number << %(</span><span class="s"></span><span class="t">)
            code(io, text.to_slice, language, nil)
            io << "</span></div>"
          end
          io << "</div>"
        end
      end

      # One version of the lines of a conflict (`Conflicts::Region`): `added` marks the ones the original did not have.
      # `start` is the number of the first line, nil when it is not known.
      def self.version(lines : Array(String), start : Int32?, added : Set(Int32), language : Syntax::Language? = nil) : String
        String.build do |io|
          io << %(<div class="diff found">)
          lines.each_with_index do |text, index|
            io << %(<div class="diff-line) << (added.includes?(index) ? " add" : "") << %("><span class="n">)
            io << start + index if start
            io << %(</span><span class="s">) << (added.includes?(index) ? "+" : "") << %(</span><span class="t">)
            code(io, text.to_slice, language, nil)
            io << "</span></div>"
          end
          io << "</div>"
        end
      end

      private def self.hunk(io : IO, hunk : Diff::Hunk, anchor : String, stepper : Stepper?, language : Syntax::Language?,
                            split : Bool, gutter : Gutter?, claims : Hash(Int32, Array(String))?) : Nil
        step = stepper.try(&.take(hunk))
        io << %(<div class="hunk-head")
        io << %( id="risk-) << step << %(" data-risk tabindex="-1") if step
        io << %(><span class="mono range">) << range(hunk) << "</span>"
        unless hunk.section.empty?
          io << %(<span class="mono faint section">)
          HTML.escape(hunk.section, io)
          io << "</span>"
        end
        tags(io, hunk)
        step(io, stepper, step) if stepper && step
        gutter.try(&.reset)
        marks = marks(hunk.lines)
        if split
          io << %(</div><div class="diff sides) << (gutter ? " blamed" : "") << %(">)
          split(io, hunk.lines, anchor, language, marks, gutter, claims)
        else
          io << %(</div><div class="diff) << (gutter ? " blamed" : "") << %(">)
          hunk.lines.each_with_index do |line, index|
            claimed(io, line.new_no, claims) unless line.kind.no_newline?
            line(io, line, anchor, language, marks.try(&.[index]?), gutter)
          end
        end
        io << "</div>"
      end

      # Old beside new: a context line fills both halves; a run of removed lines sits beside the run of added
      # lines that follows it, row by row, and the longer run leaves the other half empty.
      private def self.split(io : IO, lines : Array(Diff::Line), anchor : String, language : Syntax::Language?,
                             marks : Hash(Int32, Range(Int32, Int32))?, gutter : Gutter?,
                             claims : Hash(Int32, Array(String))?) : Nil
        index = 0
        while index < lines.size
          line = lines[index]
          if line.kind.no_newline?
            io << %(<div class="diff-line note"><span class="t">)
            HTML.escape(line.text, io)
            io << "</span></div>"
            index += 1
          elsif line.kind.context?
            claimed(io, line.new_no, claims)
            io << %(<div class="diff-row">)
            half(io, line, true, anchor, language, nil, gutter)
            half(io, line, false, anchor, language, nil, nil)
            io << "</div>"
            index += 1
          else
            removed = index
            while index < lines.size && lines[index].kind.del?
              index += 1
            end
            added = index
            while index < lines.size && lines[index].kind.add?
              index += 1
            end
            Math.max(added - removed, index - added).times do |offset|
              left = removed + offset < added ? removed + offset : nil
              right = added + offset < index ? added + offset : nil
              right.try { |at| claimed(io, lines[at].new_no, claims) }
              io << %(<div class="diff-row">)
              half(io, left.try { |at| lines[at] }, true, anchor, language, left.try { |at| marks.try(&.[at]?) }, gutter)
              half(io, right.try { |at| lines[at] }, false, anchor, language, right.try { |at| marks.try(&.[at]?) }, nil)
              io << "</div>"
            end
          end
        end
      end

      # What the author claims about the line that follows. Vintage checked that the claim points here and nothing else,
      # so it says whose words these are and never that they hold.
      private def self.claimed(io : IO, number : Int32?, claims : Hash(Int32, Array(String))?) : Nil
        return unless number && claims
        claims[number]?.try &.each do |body|
          io << %(<div class="claim-note"><span class="cap">Claim</span><span>)
          HTML.escape(body, io)
          io << "</span></div>"
        end
      end

      # One half of a split row. The old half of a context line has no id: the line's id is on the new half,
      # as in the unified view.
      private def self.half(io : IO, line : Diff::Line?, old : Bool, anchor : String, language : Syntax::Language?,
                            mark : Range(Int32, Int32)?, gutter : Gutter?) : Nil
        unless line
          io << %(<div class="diff-line none">)
          gutter.try(&.cell(io, nil))
          io << "</div>"
          return
        end
        case line.kind
        in .add?
          io << %(<div class="diff-line add" id=") << anchor << "-R" << line.new_no << %(">)
        in .del?
          io << %(<div class="diff-line del" id=") << anchor << "-L" << line.old_no << %(">)
        in .context?
          io << %(<div class="diff-line")
          io << %( id=") << anchor << "-R" << line.new_no << '"' unless old
          io << '>'
        in .no_newline?
          io << %(<div class="diff-line note">)
        end
        gutter.try(&.cell(io, line.old_no))
        io << %(<span class="n">) << (old ? line.old_no : line.new_no) << %(</span><span class="s">)
        io << sign(line.kind) << %(</span><span class="t">)
        code(io, line.text.to_slice, language, mark)
        io << "</span></div>"
      end

      # Where a removed line was replaced by one added line, the part of each that differs, by line index.
      # Only runs of the same length are paired: with three lines against five nobody can say which became which.
      private def self.marks(lines : Array(Diff::Line)) : Hash(Int32, Range(Int32, Int32))?
        marks = nil
        index = 0
        while index < lines.size
          unless lines[index].kind.del?
            index += 1
            next
          end
          removed = index
          while index < lines.size && lines[index].kind.del?
            index += 1
          end
          added = index
          while index < lines.size && lines[index].kind.add?
            index += 1
          end
          next unless added - removed == index - added
          (added - removed).times do |offset|
            ranges = Inline.between(lines[removed + offset].text.to_slice, lines[added + offset].text.to_slice) || next
            marks ||= {} of Int32 => Range(Int32, Int32)
            marks[removed + offset] = ranges[0] unless ranges[0].empty?
            marks[added + offset] = ranges[1] unless ranges[1].empty?
          end
        end
        marks
      end

      private def self.line(io : IO, line : Diff::Line, anchor : String, language : Syntax::Language?, mark : Range(Int32, Int32)?,
                            gutter : Gutter? = nil) : Nil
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
        gutter.try(&.cell(io, line.kind.add? ? nil : line.old_no))
        io << %(<span class="n">) << line.old_no << %(</span><span class="n">) << line.new_no << %(</span><span class="s">)
        io << sign(line.kind) << %(</span><span class="t">)
        code(io, line.text.to_slice, line.kind.no_newline? ? nil : language, mark)
        io << "</span></div>"
      end

      # The line's text: coloured by kind where a language is known, and the changed part marked.
      private def self.code(io : IO, bytes : Bytes, language : Syntax::Language?, mark : Range(Int32, Int32)?) : Nil
        if language
          Syntax.scan(bytes, language) { |start, stop, kind| piece(io, bytes, start, stop, kind.css, mark) }
        else
          piece(io, bytes, 0, bytes.size, nil, mark)
        end
      end

      # One piece of one kind, cut where the changed part starts and ends.
      private def self.piece(io : IO, bytes : Bytes, start : Int32, stop : Int32, css : String?, mark : Range(Int32, Int32)?) : Nil
        return span(io, bytes, start, stop, css, false) unless mark
        from = mark.begin.clamp(start, stop)
        upto = mark.end.clamp(start, stop)
        span(io, bytes, start, from, css, false)
        span(io, bytes, from, upto, css, true)
        span(io, bytes, upto, stop, css, false)
      end

      private def self.span(io : IO, bytes : Bytes, start : Int32, stop : Int32, css : String?, changed : Bool) : Nil
        return if stop <= start
        text = bytes[start, stop - start]
        return HTML.escape(text, io) unless css || changed
        io << %(<span class=") << css << (css && changed ? " " : "") << (changed ? "x" : "") << %(">)
        HTML.escape(text, io)
        io << "</span>"
      end

      # What the classifier found, except plain logic, which is what a hunk is unless something says otherwise.
      private def self.tags(io : IO, hunk : Diff::Hunk) : Nil
        hunk.tags.each do |tag|
          next if tag == Semantic::Tag::LOGIC
          io << %(<span class="tag) << (Semantic::Tag.risk(tag).high? ? " hi" : "") << %(">)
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
