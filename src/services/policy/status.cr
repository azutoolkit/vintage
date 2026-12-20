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
      # count for a proved change from an agent that has earned trust. `agents` are the reviewer agents whose
      # verdicts count for it, which only the organization's rule with `agent_review` allows.
      record Line, need : Need, approvers : Array(String), unknown_team : Bool, trusted : Bool = false,
        agents : Array(String) = [] of String do
        def count : Int32
          approvers.size + agents.size
        end

        def have : Int32
          Math.min(count, need.approvals)
        end

        def met? : Bool
          count >= need.approvals
        end

        def missing : Int32
          Math.max(need.approvals - count, 0)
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
          return "Approved by #{names.join(", ")}#{need.team ? " for @#{need.team}" : ""}." if met?
          text = "Needs #{ask}"
          text += " (#{count} so far)" unless count == 0
          text += ", because #{need.because}" unless need.because.empty?
          text += " (fewer than usual: its agent has earned trust under rule “#{need.rule}”)" if trusted
          "#{text}."
        end

        # Who approved, people first: "@ana" for a person, "agent reviewer-2" for a reviewer agent.
        def names : Array(String)
          (approvers.map { |login| "@#{login}" } + agents.map { |name| "agent #{name}" }).first(need.approvals)
        end
      end

      getter lines : Array(Line)
      getter requirements : Requirements
      # Every approval of the revision, whether a rule counts it or not.
      getter approvals : Array(Approval)

      getter proven : Proven
      # True when the policy's trust rule lowered what this revision needs.
      getter? trusted : Bool
      # The reviewer agents that approved the revision, and whether their verdicts may count at all.
      getter agent_votes : Array(String)
      getter? agents_count : Bool

      def initialize(@requirements : Requirements, @lines : Array(Line), @approvals : Array(Approval) = [] of Approval,
                     @proven : Proven = Proven.none, @trusted : Bool = false,
                     @agent_votes : Array(String) = [] of String, @agents_count : Bool = false)
      end

      # The reviewer agents counted for a requirement.
      def counted_agents : Array(String)
        lines.flat_map(&.agents)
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
      # count replaces its own, for anyone with write access only. `agent_votes` are the reviewer agents that approved;
      # with `agents_count` (`Agents::Reviewers.counts?`) up to the `agent_review` count of them fill that same line.
      def self.for(requirements : Requirements, approvals : Array(Approval), teams : Teams,
                   excluded : Set(Int64) = Set(Int64).new, proven : Proven = Proven.none, trusted : Bool = false,
                   agent_votes : Array(String) = [] of String, agents_count : Bool = false) : Status
        trust = trusted ? requirements.trust : nil
        allowed = agents_count ? requirements.agent_review : nil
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
          agents = [] of String
          if (given = allowed) && need.team.nil? && need.rule == given.rule && need.source == Need::ORGANIZATION
            agents = agent_votes.uniq.first(Math.min(given.count, need.approvals))
          end
          Line.new(need, counted.map(&.login), need.team.try { |team| !teams.known?(team) } || false, relaxed, agents)
        end
        new(requirements, lines, approvals, proven, lines.any?(&.trusted), agent_votes, agents_count)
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
