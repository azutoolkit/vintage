require "json"

module Vintage
  module Policy
    # One thing a revision still has to get: `approvals` approvals from `team`, or from anyone with write
    # access when `team` is nil. `because` finishes the sentence "Needs … because …".
    record Need, rule : String, source : String, team : String?, approvals : Int32, supervisor_counts : Bool,
      because : String do
      include JSON::Serializable

      ORGANIZATION = "organization"
      REPOSITORY   = "repository"
      BUILT_IN     = "built-in"
    end

    # What the organization's rule `rule` asks instead of its own count when the change is proved and comes from an
    # agent that has landed `after` proved changes since it last lost trust.
    record TrustNeed, rule : String, approvals : Int32, after : Int32 do
      include JSON::Serializable
    end

    # The organization's rule `rule` lets `count` of its approvals from anyone come from reviewer agents, and asks for
    # an agent review of an agent's change (`Vintage::Agents::Reviewers`).
    record AgentReviewNeed, rule : String, count : Int32 do
      include JSON::Serializable
    end

    # What the policy asks of one revision. Stored on the revision as JSON.
    class Requirements
      include JSON::Serializable

      getter needs : Array(Need)
      # Why the repository's own policy was left out, for the review page to say.
      getter problems : Array(String)
      # The rule that said nobody has to approve, when one did.
      getter waived_by : String?
      # The first matching rule that asks for a proved revision. Revisions stored before proofs read as none.
      getter proof_rule : String? = nil
      # How the approvals of anyone with write access relax for a trusted agent, when the rule asking for them says.
      getter trust : TrustNeed? = nil
      # How many approvals from anyone reviewer agents may give, when the rule asking for them says.
      getter agent_review : AgentReviewNeed? = nil

      def initialize(@needs : Array(Need) = [] of Need, @problems : Array(String) = [] of String, @waived_by : String? = nil,
                     @proof_rule : String? = nil, @trust : TrustNeed? = nil, @agent_review : AgentReviewNeed? = nil)
      end

      def proof? : Bool
        !proof_rule.nil?
      end

      def self.read(json : String?) : Requirements?
        from_json(json) if json && !json.empty?
      rescue JSON::ParseException | JSON::SerializableError
        nil
      end

      # True when the policy asks for nothing: the change is approved as it stands.
      def none? : Bool
        needs.empty? && !proof?
      end

      def teams : Array(String)
        needs.compact_map(&.team)
      end
    end
  end
end
