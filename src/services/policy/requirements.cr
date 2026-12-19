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

    # What the policy asks of one revision. Stored on the revision as JSON.
    class Requirements
      include JSON::Serializable

      getter needs : Array(Need)
      # Why the repository's own policy was left out, for the review page to say.
      getter problems : Array(String)
      # The rule that said nobody has to approve, when one did.
      getter waived_by : String?

      def initialize(@needs : Array(Need) = [] of Need, @problems : Array(String) = [] of String, @waived_by : String? = nil)
      end

      def self.read(json : String?) : Requirements?
        from_json(json) if json && !json.empty?
      rescue JSON::ParseException | JSON::SerializableError
        nil
      end

      # True when the policy asks for nothing: the change is approved as it stands.
      def none? : Bool
        needs.empty?
      end

      def teams : Array(String)
        needs.compact_map(&.team)
      end
    end
  end
end
