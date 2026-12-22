module Vintage
  module Conflicts
    # One file both sides changed: what Git merged by itself, and the regions it left to a person, in order. When it
    # cannot be shown that way, `refusal` says why.
    class Merged
      # A longer file, on either side, is not taken apart.
      LIMIT = 1_048_576
      EMPTY = "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"

      getter path : String
      getter parts : Array(String | Region)
      getter refusal : String

      def initialize(@path, @parts = [] of String | Region, @refusal = "")
      end

      def regions : Array(Region)
        parts.compact_map(&.as?(Region))
      end

      def self.read(mirror : Git::Mirror, file : Git::Mirror::Conflicted) : Merged
        ours, theirs, base = file.ours, file.theirs, file.base
        unless ours && theirs
          return refused(file, "It was deleted, renamed or replaced on one side and changed on the other.")
        end
        return refused(file, "It is a link or a submodule, not a file with lines.") unless [ours, theirs, base].compact.all?(&.file?)
        texts = [ours, base, theirs].map { |stage| stage ? mirror.blob(stage.oid, LIMIT) : "" }
        return refused(file, "It is not a text file.") unless texts.all? { |text| text.valid_encoding? && !text.includes?('\0') }

        size = marker(texts)
        parts = parse(mirror.merge_texts(ours.oid, base.try(&.oid) || EMPTY, theirs.oid, size), size, texts[0], texts[2])
        merged = new(file.path, parts)
        return refused(file, "Git cannot merge it line by line.") if merged.regions.empty?
        merged.number(mirror, {ours.oid, texts[0]}, {theirs.oid, texts[2]})
        merged
      rescue Git::TooLarge
        refused(file, "It is larger than #{LIMIT // 1_048_576} MB.")
      end

      private def self.refused(file : Git::Mirror::Conflicted, why : String) : Merged
        new(file.path, refusal: why)
      end

      # A marker longer than any run of its characters in the texts: no line of the file can be taken for one.
      private def self.marker(texts : Array(String)) : Int32
        size = 32
        while texts.any? { |text| "<|=>".each_char.any? { |char| text.includes?(char.to_s * size) } }
          size *= 2
        end
        size
      end

      # Takes the output of `Git::Mirror#merge_texts` apart.
      def self.parse(text : String, size : Int32, main : String, change : String) : Array(String | Region)
        parts = [] of String | Region
        plain = String::Builder.new
        sides = [] of String::Builder
        text.each_line(chomp: false) do |line|
          case line.chomp
          when "#{"<" * size} ours"
            parts << plain.to_s unless plain.empty?
            plain = String::Builder.new
            sides = [String::Builder.new]
          when "#{"|" * size} base", "=" * size
            sides << String::Builder.new
          when "#{">" * size} theirs"
            ours, before, theirs = sides.map(&.to_s)
            parts << Region.new(before, ours, theirs)
            sides.clear
          else
            (sides.last? || plain) << line
          end
        end
        parts << plain.to_s unless plain.empty?
        # Git ends the last line of a side before it writes a marker; the file may not have ended it.
        if (last = parts.last?).is_a?(Region)
          parts[-1] = Region.new(last.before, ended(last.main, main), ended(last.change, change))
        end
        parts
      end

      private def self.ended(region : String, file : String) : String
        file.ends_with?('\n') ? region : region.chomp
      end

      # Finds each region's first line in both files.
      protected def number(mirror : Git::Mirror, main : {String, String}, change : {String, String}) : Nil
        starts(mirror, main, &.main).each_with_index { |start, index| regions[index].main_start = start }
        starts(mirror, change, &.change).each_with_index { |start, index| regions[index].change_start = start }
      end

      # A file with every region answered by one side differs from that side only in what merged by itself, so the
      # difference between the two says how far each region has moved.
      private def starts(mirror : Git::Mirror, side : {String, String}, & : Region -> String) : Array(Int32?)
        oid, text = side
        line = 1
        answered = String::Builder.new
        found = parts.compact_map do |part|
          own = part.is_a?(Region) ? yield(part) : part
          at = {line, own} if part.is_a?(Region)
          answered << own
          line += own.count('\n')
          at
        end
        whole = answered.to_s
        moved = whole == text ? [] of {Int32, Int32, Int32, Int32} : mirror.differences(oid, mirror.store(whole))
        lines = text.lines
        found.map do |at, own|
          shift = moved.sum { |_, was, start, now| start + Math.max(now, 1) - 1 < at ? was - now : 0 }
          first = at + shift
          wanted = own.lines
          first if first >= 1 && first - 1 <= lines.size && lines[first - 1, wanted.size] == wanted
        end
      end
    end
  end
end
