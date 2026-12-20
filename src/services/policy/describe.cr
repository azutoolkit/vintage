module Vintage
  module Policy
    # Rules in words, for the settings page.
    module Describe
      WORDS = {
        Semantic::Tag::SECURITY   => "security-sensitive",
        Semantic::Tag::CONTRACT   => "contract",
        Semantic::Tag::WEAKENED   => "weakened-test",
        Semantic::Tag::API        => "public API",
        Semantic::Tag::LOGIC      => "logic",
        Semantic::Tag::TESTS      => "test",
        Semantic::Tag::MOVED      => "moved-code",
        Semantic::Tag::GENERATED  => "generated-file",
        Semantic::Tag::FORMATTING => "formatting",
        Semantic::Tag::COMMENTS   => "comment and docs",
      }

      def self.when(rule : Rule) : String
        return "Every change" if rule.unconditional?
        parts = [] of String
        paths = rule.paths.join(", ")
        if !rule.tags.empty? && !rule.paths.empty?
          parts << "#{words(rule.tags)} changes in files matching #{paths}"
        elsif !rule.tags.empty?
          parts << "any #{words(rule.tags)} change"
        elsif !rule.paths.empty?
          parts << "any file matching #{paths}"
        end
        parts << "every file has only #{words(rule.only_tags)} changes" unless rule.only_tags.empty?
        parts << (parts.empty? ? "a change that goes beyond what its review says" : "where it goes beyond what its review says") if rule.beyond_intent
        text = parts.join(", and ")
        "#{text[0].upcase}#{text[1..]}"
      end

      def self.then(rule : Rule) : String
        text = approvals(rule.team, rule.approvals)
        text += rule.approvals == 0 ? ", but a proved revision" : ", and a proved revision" if rule.proof
        rule.trust.try do |trust|
          fewer = trust.approvals == 0 ? "no approval" : "#{trust.approvals} approval#{trust.approvals == 1 ? "" : "s"}"
          text += "; #{fewer} for a proved change from an agent that has landed #{trust.after} proved change#{trust.after == 1 ? "" : "s"} since it last lost trust"
        end
        if rule.agent_review > 0
          text += "; a reviewer agent is asked, and on an agent's change of low or medium risk #{rule.agent_review == 1 ? "1 of them" : "#{rule.agent_review} of them"} may come from reviewer agents"
        end
        text + (rule.team && rule.supervisor_counts ? ". An agent's supervisor counts." : "")
      end

      # What the `reverts` setting asks of a revert Vintage built. Teams still apply.
      def self.reverts(count : Int32) : String
        base = count == 0 ? "No approval from anyone with write access" : approvals(nil, count)
        "#{base}; teams still apply"
      end

      def self.approvals(team : String?, count : Int32) : String
        return "No approval needed" if count == 0
        "#{count} approval#{count == 1 ? "" : "s"} from #{team ? "@#{team}" : "a member with write access"}"
      end

      private def self.words(tags : Array(String)) : String
        names = Semantic::Tag.sorted(tags).map { |tag| WORDS[tag]? || tag }
        names.size > 1 ? "#{names[0..-2].join(", ")} or #{names.last}" : names.first? || ""
      end
    end

    # The policy an owner starts from on an organization that has none.
    EXAMPLE = <<-YAML
      # One approval from a member with write access, unless a rule below asks for more.
      default:
        approvals: 1

      rules:
        - name: auth-logic
          when:
            paths: ["**/auth/**"]
            tags: [security_sensitive, internal_logic]
          require:
            team: sec-team
            approvals: 1

        - name: public-api
          when:
            tags: [public_api_change]
          require:
            team: api-owners
            approvals: 1
      YAML
  end
end
