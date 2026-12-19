module Vintage
  module Threads
    BODY_MAX    = 10_000
    SNIPPET_MAX =    400

    # What a person wrote that cannot be accepted. `message` is shown to them.
    class Refused < Exception
    end

    # Where a line is in a file's diff.
    module Anchor
      # The diff row of `line`: an added or unchanged line on the new side, a removed line on the old side.
      def self.row(hunks : Array(Diff::Hunk), side : String, line : Int32) : Diff::Line?
        hunks.each do |hunk|
          hunk.lines.each do |row|
            if side == ReviewThread::OLD_SIDE
              return row if row.kind.del? && row.old_no == line
            elsif (row.kind.add? || row.kind.context?) && row.new_no == line
              return row
            end
          end
        end
        nil
      end

      # The id of that row on a page that draws the file under `anchor` (see `Reviews::DiffHtml`).
      def self.id(anchor : String, side : String, line : Int32) : String
        "#{anchor}-#{side == ReviewThread::OLD_SIDE ? "L" : "R"}#{line}"
      end

      # Where line `line` of the old file is in the new file, given the hunks of the diff between them.
      # Nil when the line was removed or rewritten.
      def self.follow(hunks : Array(Diff::Hunk), line : Int32) : Int32?
        offset = 0
        hunks.each do |hunk|
          # A hunk with no lines on one side names the line before the gap.
          old_start = hunk.old_count == 0 ? hunk.old_start + 1 : hunk.old_start
          new_start = hunk.new_count == 0 ? hunk.new_start + 1 : hunk.new_start
          return line + offset if line < old_start
          if line < old_start + hunk.old_count
            kept = hunk.lines.find { |row| row.kind.context? && row.old_no == line }
            return kept.try(&.new_no)
          end
          offset = (new_start + hunk.new_count) - (old_start + hunk.old_count)
        end
        line + offset
      end
    end
  end
end
