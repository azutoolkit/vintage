module Vintage
  # What kind of change a hunk is, worked out from the diff alone. The tags decide how closely a change has to be
  # read (`Risk`) and which policy rules apply to it.
  #
  # This is a rule-based classifier: it reads paths and changed lines, it does not parse the language. It is
  # built to err towards the riskier tag: a hunk is only called mechanical when its changed lines prove it.
  module Semantic
    # Raise this when the rules change: revisions classified by an older version are classified again.
    VERSION = 2

    enum Risk
      Low
      Medium
      High

      def key : String
        to_s.downcase
      end

      def label : String
        to_s
      end

      def self.from(key : String?) : Risk
        parse?(key || "") || Medium
      end
    end

    module Tag
      COMMENTS   = "comments_only"
      FORMATTING = "formatting_only"
      TESTS      = "test_only"
      GENERATED  = "generated"
      MOVED      = "moved"
      LOGIC      = "internal_logic"
      API        = "public_api_change"
      SECURITY   = "security_sensitive"
      CONTRACT   = "contract_change"
      WEAKENED   = "test_weakened"

      # In the order a reader should care about them.
      ALL = [SECURITY, CONTRACT, WEAKENED, API, LOGIC, TESTS, MOVED, GENERATED, FORMATTING, COMMENTS]

      LABELS = {
        COMMENTS => "Comments and docs only", FORMATTING => "Formatting only", TESTS => "Tests only",
        GENERATED => "Generated", MOVED => "Moved, no edits", LOGIC => "Logic",
        API => "Public API change", SECURITY => "Security sensitive", CONTRACT => "Contract changed",
        WEAKENED => "Tests weakened",
      }

      def self.label(tag : String) : String
        LABELS[tag]? || tag
      end

      def self.risk(tag : String) : Risk
        case tag
        when SECURITY, CONTRACT, WEAKENED, API then Risk::High
        when LOGIC                             then Risk::Medium
        else                                        Risk::Low
        end
      end

      def self.risk(tags : Enumerable(String)) : Risk
        tags.max_of? { |tag| risk(tag) } || Risk::Medium
      end

      def self.sorted(tags : Enumerable(String)) : Array(String)
        tags.to_a.uniq.sort_by! { |tag| ALL.index(tag) || ALL.size }
      end

      def self.join(tags : Enumerable(String)) : String
        sorted(tags).join(",")
      end

      def self.split(tags : String?) : Array(String)
        (tags || "").split(',', remove_empty: true)
      end
    end
  end
end
