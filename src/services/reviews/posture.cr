module Vintage
  module Reviews
    # How carefully a revision asks to be read, said as a short list of things to check before approving. It is
    # built from what Vintage already knows (the intent check's findings, the claims that point outside the
    # diff); it decides nothing: the policy does.
    module Posture
      FINDING  = "finding"
      OUTSIDE  = "outside"
      MISMATCH = "mismatch"

      # `path` and `line` say where the check is about; both are nil for the mismatch as a whole. `position` is the claim's, for a check about one.
      record Check, kind : String, sentence : String, path : String? = nil, line : Int32? = nil, position : Int32? = nil

      # `outside` are the claims that point at a line this revision does not change.
      def self.checks(findings : Array(Intent::Finding), outside : Array(Claim)) : Array(Check)
        checks = findings.map do |finding|
          Check.new(FINDING, "Confirm that the #{change(finding.tag)} in #{finding.path} is intended.", finding.path)
        end
        outside.each do |claim|
          path = claim.path || next
          where = claim.line ? "#{File.basename(path)}:#{claim.line}" : File.basename(path)
          checks << Check.new(OUTSIDE, "Check #{where}: the author points at it, and it is not part of the diff.", path, claim.line, claim.position)
        end
        checks << Check.new(MISMATCH, "Resolve the mismatch between the description and the diff, or approve knowing it.") unless findings.empty?
        checks
      end

      # "Elevated caution", or "" for a revision that asks for nothing beyond its risk.
      def self.level(risk : Semantic::Risk, findings : Int32) : String
        return "" if findings == 0
        risk.high? ? "High caution" : "Elevated caution"
      end

      # What the level comes from: "The description and the diff disagree · 1 line outside the diff".
      def self.summary(findings : Int32, outside : Int32) : String
        parts = [] of String
        parts << "The description and the diff disagree" if findings > 0
        parts << "#{outside} #{outside == 1 ? "line" : "lines"} outside the diff" if outside > 0
        parts.join(" · ")
      end

      private def self.change(tag : String) : String
        case tag
        when Semantic::Tag::SECURITY then "security-sensitive change"
        when Semantic::Tag::API      then "public API change"
        else                              "logic change"
        end
      end
    end
  end
end
