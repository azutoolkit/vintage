module Vintage
  module Policy
    # Decides what a change needs from the organization's policy and the repository's own.
    #
    # Every rule that names a team and matches adds that team. Without a team, the first matching rule of the
    # organization says how many approvals from anyone with write access are needed; when no rule asks for
    # anything, the default does. A repository's policy can add teams, raise counts and ask for a proof. It
    # cannot remove a team, lower a count or drop a proof the organization asks for. An organization rule's `trust`
    # is kept only while that rule is the one asking for approvals from anyone; it never touches a team. So is its
    # `agent_review`, the approvals from anyone that reviewer agents may give.
    #
    # A `revert` (a revision whose head is the commit `Landing::Revert` built) gets the organization's `reverts`
    # count, raised by the repository's, from anyone instead; without the organization's setting it is judged like
    # any change. Teams still apply; trust and proof do not, as a revert comes from a person and declares no proof.
    module Engine
      VERSION = 6

      # One changed file as the rules see it. `beyond` is whether it goes beyond what the review says (`Vintage::Intent`).
      record Subject, path : String, tags : Array(String), weight : Int32 = 0, beyond : Bool = false

      PHRASES = {
        Semantic::Tag::SECURITY   => "security-sensitive code changed in",
        Semantic::Tag::CONTRACT   => "a contract changed in",
        Semantic::Tag::WEAKENED   => "tests were weakened in",
        Semantic::Tag::API        => "the public API changed in",
        Semantic::Tag::LOGIC      => "logic changed in",
        Semantic::Tag::TESTS      => "tests changed in",
        Semantic::Tag::MOVED      => "code moved in",
        Semantic::Tag::GENERATED  => "generated files changed in",
        Semantic::Tag::FORMATTING => "formatting changed in",
        Semantic::Tag::COMMENTS   => "comments or docs changed in",
      }

      def self.evaluate(organization : Document, repository : Document?, files : Array(Subject),
                        problems : Array(String) = [] of String, revert : Bool = false) : Requirements
        teams = {} of String => Need
        anyone = nil
        waived = nil
        proof = nil
        trust = nil
        agents = nil

        organization.rules.each do |rule|
          next unless because = match(rule, files)
          proof ||= rule.name if rule.proof
          if rule.team
            add(teams, need(rule, Need::ORGANIZATION, because))
          elsif anyone.nil?
            anyone = need(rule, Need::ORGANIZATION, because)
            waived = rule.name if rule.approvals == 0
            trust = rule.trust.try { |given| TrustNeed.new(rule.name, given.approvals, given.after) }
            agents = AgentReviewNeed.new(rule.name, rule.agent_review) if rule.agent_review > 0
          end
        end

        (repository.try(&.rules) || [] of Rule).each do |rule|
          next unless because = match(rule, files)
          proof ||= rule.name if rule.proof
          found = need(rule, Need::REPOSITORY, because)
          if rule.team
            add(teams, found)
          elsif rule.approvals > (anyone.try(&.approvals) || 0)
            anyone = found
            trust = nil
            agents = nil
          end
        end

        if anyone.nil? && teams.empty?
          count = organization.default_approvals
          anyone = Need.new("default", Need::BUILT_IN, nil, count, true, "") if count > 0
          waived = "default" if count == 0
        end
        if revert && (needed = reverts(organization, repository))
          anyone = needed > 0 ? Need.new(REVERTS, Need::ORGANIZATION, nil, needed, false, "Vintage built this revert") : nil
          waived = REVERTS
          trust = nil
          agents = nil
          proof = nil
        end
        anyone = nil if anyone.try(&.approvals) == 0
        trust = nil unless anyone
        agents = nil unless anyone
        waived = nil unless anyone.nil? && teams.empty? && proof.nil?

        needs = teams.values
        anyone.try { |found| needs << found }
        Requirements.new(needs, problems, waived, proof, trust, agents)
      end

      # What a revert needs from anyone: the organization's count, raised by the repository's. A repository's setting
      # alone counts for nothing, so it cannot loosen what its organization did not.
      private def self.reverts(organization : Document, repository : Document?) : Int32?
        count = organization.revert_approvals || return
        {count, repository.try(&.revert_approvals) || 0}.max
      end

      # Why `rule` applies to the change, or nil when it does not.
      def self.match(rule : Rule, files : Array(Subject)) : String?
        return if files.empty?
        return "every change needs it" if rule.unconditional?
        return unless rule.only_tags.empty? || files.all? { |file| !file.tags.empty? && (file.tags - rule.only_tags).empty? }

        patterns = rule.paths.map { |path| Glob.regex(path) }
        matched = files.select do |file|
          (patterns.empty? || patterns.any?(&.matches?(file.path))) &&
            (rule.tags.empty? || rule.tags.any? { |tag| file.tags.includes?(tag) }) &&
            (!rule.beyond_intent || file.beyond)
        end
        return if matched.empty?
        because(rule, matched)
      end

      private def self.because(rule : Rule, matched : Array(Subject)) : String
        if rule.beyond_intent
          rest = matched.size - 1
          return "the change goes beyond what it says in #{matched.max_by(&.weight).path}#{rest > 0 ? " and #{rest} more file#{rest == 1 ? "" : "s"}" : ""}"
        end
        wanted = rule.tags.empty? ? rule.only_tags : rule.tags
        tag = Semantic::Tag::ALL.find { |known| wanted.includes?(known) && matched.any?(&.tags.includes?(known)) }
        among = tag ? matched.select(&.tags.includes?(tag)) : matched
        top = among.max_by(&.weight)
        rest = matched.size - 1
        more = rest > 0 ? " and #{rest} more file#{rest == 1 ? "" : "s"}" : ""
        tag ? "#{PHRASES[tag]} #{top.path}#{more}" : "#{top.path}#{more} changed"
      end

      private def self.need(rule : Rule, source : String, because : String) : Need
        Need.new(rule.name, source, rule.team, rule.approvals, rule.supervisor_counts, because)
      end

      # A team asked for twice needs the larger count, under the first rule's name, and the stricter answer to
      # whether the author's supervisor counts.
      private def self.add(teams : Hash(String, Need), found : Need) : Nil
        key = found.team.not_nil!.downcase
        if existing = teams[key]?
          teams[key] = existing.copy_with(approvals: Math.max(existing.approvals, found.approvals),
            supervisor_counts: existing.supervisor_counts && found.supervisor_counts)
        else
          teams[key] = found
        end
      end
    end
  end
end
