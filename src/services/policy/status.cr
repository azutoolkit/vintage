module Vintage
  module Policy
    # Who is in which GitHub team of one organization, by GitHub user id.
    class Teams
      def initialize(@members : Hash(String, Set(Int64)) = {} of String => Set(Int64))
      end

      def self.for(organization : Organization) : Teams
        teams = Team.where(organization_id: organization.id.not_nil!).all
        members = {} of String => Set(Int64)
        slugs = {} of Int64 => String
        teams.each do |team|
          slugs[team.id.not_nil!] = team.slug.downcase
          members[team.slug.downcase] = Set(Int64).new
        end
        unless slugs.empty?
          TeamMember.where(team_id: slugs.keys).all.each do |member|
            slugs[member.team_id]?.try { |slug| members[slug] << member.github_user_id }
          end
        end
        new(members)
      end

      def known?(slug : String) : Bool
        @members.has_key?(slug.downcase)
      end

      def members(slug : String) : Set(Int64)
        @members[slug.downcase]? || Set(Int64).new
      end

      def member?(slug : String, github_user_id : Int64) : Bool
        @members[slug.downcase]?.try(&.includes?(github_user_id)) || false
      end
    end

    # How far a revision is from what the policy asks, given the approvals it has and its proof.
    class Status
      # Where the revision's proof stands: `state` is a `Proof` state, nil when the revision has none.
      record Proven, state : String?, reason : String? do
        def self.none : Proven
          new(nil, nil)
        end

        def proved? : Bool
          state == ::Proof::PROVED
        end
      end

      # The policy's ask for a proof, when it makes one.
      record ProofLine, rule : String, proven : Proven do
        def met? : Bool
          proven.proved?
        end

        def sentence : String
          return "Proved. #{proven.reason}" if met?
          because = "because rule “#{rule}” asks for one"
          case proven.state
          when nil                                 then "Needs a proof, #{because}. The change declares none."
          when ::Proof::BUILDING, ::Proof::TESTING then "Needs a proof, #{because}. It is being proved."
          else                                          "Needs a proof, #{because}. #{proven.reason}"
          end
        end
      end
      # One requirement with the approvals that count for it. `trusted` when the policy's trust rule lowered its
      # count for a proved change from an agent that has earned trust.
      record Line, need : Need, approvers : Array(String), unknown_team : Bool, trusted : Bool = false do
        def have : Int32
          Math.min(approvers.size, need.approvals)
        end

        def met? : Bool
          approvers.size >= need.approvals
        end

        def missing : Int32
          Math.max(need.approvals - approvers.size, 0)
        end

        def who : String
          need.team ? "@#{need.team}" : "a member with write access"
        end

        # "1 approval from @sec-team"
        def ask(count : Int32 = need.approvals) : String
          "#{count} approval#{count == 1 ? "" : "s"} from #{who}"
        end

        def sentence : String
          return "No approval needed: the change is proved and its agent has earned trust under rule “#{need.rule}”." if trusted && need.approvals == 0
          return "Approved by #{approvers.first(need.approvals).map { |login| "@#{login}" }.join(", ")}#{need.team ? " for @#{need.team}" : ""}." if met?
          text = "Needs #{ask}"
          text += " (#{approvers.size} so far)" unless approvers.empty?
          text += ", because #{need.because}" unless need.because.empty?
          text += " (fewer than usual: its agent has earned trust under rule “#{need.rule}”)" if trusted
          "#{text}."
        end
      end

      getter lines : Array(Line)
      getter requirements : Requirements
      # Every approval of the revision, whether a rule counts it or not.
      getter approvals : Array(Approval)

      getter proven : Proven
      # True when the policy's trust rule lowered what this revision needs.
      getter? trusted : Bool

      def initialize(@requirements : Requirements, @lines : Array(Line), @approvals : Array(Approval) = [] of Approval,
                     @proven : Proven = Proven.none, @trusted : Bool = false)
      end

      def proof_line : ProofLine?
        requirements.proof_rule.try { |rule| ProofLine.new(rule, proven) }
      end

      def proof_met? : Bool
        proof_line.try(&.met?) != false
      end

      # Every requirement in words: the approvals, then the proof.
      def sentences : Array(String)
        lines.map(&.sentence) + (proof_line.try { |line| [line.sentence] } || [] of String)
      end

      def approved_by?(github_user_id : Int64?) : Bool
        !github_user_id.nil? && approvals.any? { |approval| approval.github_user_id == github_user_id }
      end

      # `excluded` are people whose approval does not count for a team: the supervisor of the agent that wrote
      # the change, unless the rule says `supervisor_counts`. `trusted` is `Agents::Trust.applies?`: the trust rule's
      # count replaces its own, for anyone with write access only.
      def self.for(requirements : Requirements, approvals : Array(Approval), teams : Teams,
                   excluded : Set(Int64) = Set(Int64).new, proven : Proven = Proven.none, trusted : Bool = false) : Status
        trust = trusted ? requirements.trust : nil
        lines = requirements.needs.map do |need|
          relaxed = !trust.nil? && need.team.nil? && need.rule == trust.rule && need.source == Need::ORGANIZATION
          need = need.copy_with(approvals: trust.not_nil!.approvals) if relaxed
          counted = approvals.select do |approval|
            if team = need.team
              teams.member?(team, approval.github_user_id) &&
                (need.supervisor_counts || !excluded.includes?(approval.github_user_id))
            else
              true
            end
          end
          Line.new(need, counted.map(&.login), need.team.try { |team| !teams.known?(team) } || false, relaxed)
        end
        new(requirements, lines, approvals, proven, lines.any?(&.trusted))
      end

      def satisfied? : Bool
        lines.all?(&.met?) && proof_met?
      end

      # True when nobody has to approve at all.
      def waived? : Bool
        requirements.none?
      end

      def open : Array(Line)
        lines.reject(&.met?)
      end

      # Only approvals from anyone with write access are missing: the kind a batch approval may give.
      def anyone_only? : Bool
        !satisfied? && proof_met? && open.all?(&.need.team.nil?)
      end

      # "@sec-team", "1 approval" or "a proof": what the inbox shows a review is waiting for.
      def waiting_for : String
        missing = open
        parts = missing.compact_map(&.need.team).map { |team| "@#{team}" }
        count = missing.sum(&.missing)
        parts << "#{count} approval#{count == 1 ? "" : "s"}" if parts.empty? && count > 0
        parts << "a proof" unless proof_met?
        parts.join(", ")
      end
    end
  end
end
