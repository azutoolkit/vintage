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

    # How far a revision is from what the policy asks, given the approvals it has.
    class Status
      # One requirement with the approvals that count for it.
      record Line, need : Need, approvers : Array(String), unknown_team : Bool do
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
          return "Approved by #{approvers.first(need.approvals).map { |login| "@#{login}" }.join(", ")}#{need.team ? " for @#{need.team}" : ""}." if met?
          text = "Needs #{ask}"
          text += " (#{approvers.size} so far)" unless approvers.empty?
          text += ", because #{need.because}" unless need.because.empty?
          "#{text}."
        end
      end

      getter lines : Array(Line)
      getter requirements : Requirements
      # Every approval of the revision, whether a rule counts it or not.
      getter approvals : Array(Approval)

      def initialize(@requirements : Requirements, @lines : Array(Line), @approvals : Array(Approval) = [] of Approval)
      end

      def approved_by?(github_user_id : Int64?) : Bool
        !github_user_id.nil? && approvals.any? { |approval| approval.github_user_id == github_user_id }
      end

      # `excluded` are people whose approval does not count for a team: the supervisor of the agent that wrote
      # the change, unless the rule says `supervisor_counts`.
      def self.for(requirements : Requirements, approvals : Array(Approval), teams : Teams,
                   excluded : Set(Int64) = Set(Int64).new) : Status
        lines = requirements.needs.map do |need|
          counted = approvals.select do |approval|
            if team = need.team
              teams.member?(team, approval.github_user_id) &&
                (need.supervisor_counts || !excluded.includes?(approval.github_user_id))
            else
              true
            end
          end
          Line.new(need, counted.map(&.login), need.team.try { |team| !teams.known?(team) } || false)
        end
        new(requirements, lines, approvals)
      end

      def satisfied? : Bool
        lines.all?(&.met?)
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
        !satisfied? && open.all?(&.need.team.nil?)
      end

      # "@sec-team" or "1 approval": what the inbox shows a review is waiting for.
      def waiting_for : String
        missing = open
        teams = missing.compact_map(&.need.team).map { |team| "@#{team}" }
        return teams.join(", ") unless teams.empty?
        count = missing.sum(&.missing)
        "#{count} approval#{count == 1 ? "" : "s"}"
      end
    end
  end
end
