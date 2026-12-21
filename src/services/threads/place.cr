module Vintage
  module Threads
    # Where a comment about a line sits in a revision's diff. A thread and a draft are checked by the same rule,
    # so a draft that was accepted can always be posted.
    module Place
      CONTEXT = 3

      record Found, path : String, side : String, line : Int32, snippet : String

      # The place `path` and `line` name in `revision`, or nil when neither is given (the whole change).
      # Raises `Refused` for a line that is not in the diff.
      def self.of(revision : Revision, path : String?, side : String, line : Int32?) : Found?
        return unless path || line
        raise Refused.new("Name both the file and the line, or neither") unless path && line
        raise Refused.new("#{revision.label} has not been read yet") unless revision.ready?
        side = ReviewThread::NEW_SIDE unless side == ReviewThread::OLD_SIDE
        file = RevisionFile.where(revision_id: revision.id.not_nil!, path: path).first ||
               raise Refused.new("#{path} is not a file of #{revision.label}")
        row = Anchor.row(file.to_change.hunks, side, line) ||
              raise Refused.new("Line #{line} of #{path} is not part of #{revision.label}'s diff")
        Found.new(path, side, line, row.text[0, SNIPPET_MAX])
      end

      # The line with up to `CONTEXT` diff lines either side, signed and numbered, as an agent reads it:
      #
      #      3  def greet(name)
      #     +4    "Good day"
      #      5  end
      #
      # Empty when the line is no longer in that revision's diff.
      def self.context(revision_id : Int64, path : String, side : String, line : Int32) : String
        file = RevisionFile.where(revision_id: revision_id, path: path).first || return ""
        file.to_change.hunks.each do |hunk|
          rows = hunk.lines
          at = rows.index do |row|
            side == ReviewThread::OLD_SIDE ? (row.kind.del? && row.old_no == line) : ((row.kind.add? || row.kind.context?) && row.new_no == line)
          end
          next unless at
          from = Math.max(at - CONTEXT, 0)
          return rows[from..Math.min(at + CONTEXT, rows.size - 1)].map do |row|
            "#{row.kind.sign}#{row.kind.del? ? row.old_no : row.new_no}  #{row.text[0, SNIPPET_MAX]}"
          end.join("\n")
        end
        ""
      end
    end
  end
end
