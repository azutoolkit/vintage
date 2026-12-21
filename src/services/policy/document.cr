require "yaml"

module Vintage
  module Policy
    # A policy that cannot be used, with every reason found.
    class Invalid < Exception
      getter problems : Array(String)

      def initialize(@problems : Array(String))
        super(@problems.join("; "))
      end
    end

    # What a rule asks of a proved change from an agent that has landed `after` proved changes since it last lost
    # trust: `approvals` approvals instead of the rule's own count.
    record Trust, approvals : Int32, after : Int32 do
      include JSON::Serializable
    end

    # One rule: when a change matches `paths`, `tags` and `only_tags` (and with `beyond_intent`, only in files that
    # go beyond what its review says: `Vintage::Intent`), it needs `approvals` approvals, from `team` when one is
    # named and otherwise from anyone with write access, and with `proof` a proved revision.
    record Rule, name : String, paths : Array(String), tags : Array(String), only_tags : Array(String),
      team : String?, approvals : Int32, supervisor_counts : Bool, proof : Bool = false, trust : Trust? = nil,
      agent_review : Int32 = 0, beyond_intent : Bool = false do
      def unconditional? : Bool
        paths.empty? && tags.empty? && only_tags.empty? && !beyond_intent
      end
    end

    # One `visibility` entry: files matching `paths` (in `repositories`, or in every repository when none is named)
    # are shown inside Vintage only to members of `teams` (`Vintage::Repositories::Visibility`).
    record Hidden, paths : Array(String), teams : Array(String), repositories : Array(String) = [] of String

    # A parsed policy: the organization's default, or a repository's `.vintage/policy.yml`.
    #
    #     default:
    #       approvals: 1
    #     rules:
    #       - name: auth-logic
    #         when:
    #           paths: ["**/auth/**"]
    #           tags: [security_sensitive, internal_logic]
    #         require:
    #           team: sec-team
    #           approvals: 1
    #           proof: true
    #       - name: trusted-agents
    #         when:
    #           only_tags: [internal_logic, test_only]
    #         require:
    #           approvals: 1
    #         trust:
    #           approvals: 0
    #           after: 5
    #       - name: agent-reviewed
    #         when:
    #           tags: [internal_logic]
    #         require:
    #           approvals: 2
    #           agent_review: 1
    #       - name: says-less-than-it-does
    #         when:
    #           beyond_intent: true
    #         require:
    #           approvals: 2
    #     reverts:
    #       approvals: 0
    #     visibility:
    #       - paths: ["infra/secrets/**"]
    #         teams: [security]
    #     sole_maintainer: true
    #
    # `sole_maintainer` (organization only) lets the only member of an organization approve a review they opened
    # (`Vintage::Reviews::Approve.alone?`). With a second member it changes nothing.
    #
    # `visibility` (organization only) hides files inside Vintage from everyone but the teams named and the
    # organization's owners. It does not stop a clone: GitHub decides who can fetch the repository.
    #
    # `reverts` (opt-in) is what a revert Vintage built needs from anyone with write access instead; teams still
    # apply. A repository's file may say it too, and only raises the organization's count.
    #
    # `agent_review` (organization only, never with a team) asks a reviewer agent to review a change of an agent and
    # lets that many of the rule's approvals come from reviewer agents (`Vintage::Agents::Reviewers`).
    #
    # Parsing is strict: an unknown key or tag is an error, so a typo cannot quietly loosen a rule.
    class Document
      MAX_BYTES     = 32_768
      MAX_RULES     =     50
      MAX_PATHS     =     20
      MAX_APPROVALS =     10
      MAX_AFTER     =    100
      MAX_HIDDEN    =     50
      MAX_TEAMS     =     20
      REPOSITORY    = /\A[A-Za-z0-9._-]{1,100}\z/
      NAME          = /\A[a-z0-9][a-z0-9_-]{0,39}\z/
      TEAM          = /\A[a-z0-9][a-z0-9._-]{0,99}\z/i
      # Stored in place of a repository policy that was too large to read.
      TOO_LARGE = "# vintage: this policy file is too large to read"

      getter rules : Array(Rule)
      getter default_approvals : Int32
      # What a revert Vintage built needs from anyone with write access; nil when the policy does not say.
      getter revert_approvals : Int32?

      # The paths shown only to some teams. Empty in a repository's policy.
      getter visibility : Array(Hidden)

      # Whether the organization's only member may approve a review they opened. False in a repository's policy.
      getter? sole_maintainer : Bool

      def initialize(@rules : Array(Rule) = [] of Rule, @default_approvals : Int32 = 1, @revert_approvals : Int32? = nil,
                     @visibility : Array(Hidden) = [] of Hidden, @sole_maintainer : Bool = false)
      end

      def self.empty : Document
        new
      end

      # The document in `text`. Blank text is the empty policy. Raises `Invalid`. A `repository` policy may not
      # use `trust`: only the organization relaxes a rule.
      def self.parse(text : String?, repository : Bool = false) : Document
        return empty if text.nil? || text.strip.empty?
        raise Invalid.new(["it is larger than #{MAX_BYTES // 1024} KB"]) if text.bytesize > MAX_BYTES || text == TOO_LARGE
        Reader.new(YAML.parse(text), repository).document
      rescue ex : YAML::ParseException
        raise Invalid.new(["it is not valid YAML (line #{ex.line_number}: #{ex.message.to_s.split(" at line").first})"])
      end

      def self.valid?(text : String?, repository : Bool = false) : Bool
        parse(text, repository)
        true
      rescue Invalid
        false
      end

      # Reads the YAML tree, collecting every problem before giving up.
      private class Reader
        @problems = [] of String

        def initialize(@root : YAML::Any, @repository : Bool = false)
        end

        def document : Document
          rules = [] of Rule
          default = 1
          reverts = nil
          hidden = [] of Hidden
          sole = false
          if list = @root.as_a?
            rules = rules(list)
          elsif map = @root.as_h?
            keys(map, %w[default rules reverts visibility sole_maintainer], "the policy")
            hidden = visibility(map[YAML::Any.new("visibility")]?)
            sole = sole_maintainer(map)
            default = default(map[YAML::Any.new("default")]?)
            reverts = reverts(map[YAML::Any.new("reverts")]?)
            rules = rules(map[YAML::Any.new("rules")]?.try(&.as_a?) || [] of YAML::Any)
            problem "“rules” must be a list" if (found = map[YAML::Any.new("rules")]?) && !found.as_a? && !found.raw.nil?
          elsif !@root.raw.nil?
            problem "it must be a list of rules, or a mapping with “rules”"
          end
          raise Invalid.new(@problems) unless @problems.empty?
          Document.new(rules, default, reverts, hidden, sole)
        end

        # Only the organization says who may approve their own review: a repository's file is written by whoever
        # can push to it.
        private def sole_maintainer(map : Hash(YAML::Any, YAML::Any)) : Bool
          return false unless map.has_key?(YAML::Any.new("sole_maintainer"))
          if @repository
            problem "a repository policy cannot let an author approve, so “sole_maintainer” is only for the organization's policy"
            return false
          end
          flag(map, "sole_maintainer", "the policy")
        end

        private def default(node : YAML::Any?) : Int32
          return 1 unless node
          unless map = node.as_h?
            problem "“default” must be a mapping with “approvals”"
            return 1
          end
          keys(map, %w[approvals], "“default”")
          count(map[YAML::Any.new("approvals")]?, "“default”", 0)
        end

        private def reverts(node : YAML::Any?) : Int32?
          return unless node
          unless map = node.as_h?
            problem "“reverts” must be a mapping with “approvals”"
            return
          end
          keys(map, %w[approvals], "“reverts”")
          unless map.has_key?(YAML::Any.new("approvals"))
            problem "“reverts” needs “approvals”: how many approvals a revert Vintage built needs"
            return
          end
          count(map[YAML::Any.new("approvals")]?, "“reverts”", 0)
        end

        # Only the organization hides paths: a repository's file is written by whoever can push to it.
        private def visibility(node : YAML::Any?) : Array(Hidden)
          found = [] of Hidden
          return found if node.nil? || node.raw.nil?
          if @repository
            problem "a repository policy cannot hide paths, so “visibility” is only for the organization's policy"
            return found
          end
          unless list = node.as_a?
            problem "“visibility” must be a list of entries with “paths” and “teams”"
            return found
          end
          problem "“visibility” has more than #{MAX_HIDDEN} entries" if list.size > MAX_HIDDEN
          list.first(MAX_HIDDEN).each_with_index do |entry, index|
            label = "“visibility” entry #{index + 1}"
            unless map = entry.as_h?
              problem "#{label} must be a mapping with “paths” and “teams”"
              next
            end
            keys(map, %w[paths teams repositories], label)
            before = @problems.size
            paths = strings(map[YAML::Any.new("paths")]?, "paths", label)
            problem "#{label} needs “paths”: the files it hides" if paths.empty?
            problem "#{label} lists more than #{MAX_PATHS} paths" if paths.size > MAX_PATHS
            paths.each { |path| problem "#{label} has a path pattern that cannot be used: “#{path[0, 60]}”" unless Glob.valid?(path) }
            teams = strings(map[YAML::Any.new("teams")]?, "teams", label).map(&.lchop('@'))
            problem "#{label} needs “teams”: who still sees those files" if teams.empty?
            problem "#{label} lists more than #{MAX_TEAMS} teams" if teams.size > MAX_TEAMS
            teams.each { |team| problem "#{label} names a team that is not a GitHub slug: “#{team[0, 40]}”" unless team.matches?(TEAM) }
            repositories = strings(map[YAML::Any.new("repositories")]?, "repositories", label)
            repositories.each do |name|
              problem "#{label} names a repository that cannot exist: “#{name[0, 40]}”. Give its name without the owner" unless name.matches?(REPOSITORY)
            end
            found << Hidden.new(paths, teams, repositories) if @problems.size == before
          end
          found
        end

        private def rules(list : Array(YAML::Any)) : Array(Rule)
          problem "it has more than #{MAX_RULES} rules" if list.size > MAX_RULES
          seen = Set(String).new
          found = [] of Rule
          list.first(MAX_RULES).each_with_index do |node, index|
            next unless rule = rule(node, index + 1)
            problem "two rules are named “#{rule.name}”" unless seen.add?(rule.name)
            found << rule
          end
          found
        end

        private def rule(node : YAML::Any, position : Int32) : Rule?
          unless map = node.as_h?
            problem "rule #{position} must be a mapping"
            return
          end
          name = map[YAML::Any.new("name")]?.try(&.as_s?) || ""
          label = name.empty? ? "rule #{position}" : "rule “#{name[0, 40]}”"
          problem "#{label} needs a “name” of lower-case letters, digits, “-” and “_”" unless name.matches?(NAME)
          keys(map, %w[name when require trust], label)

          paths, tags, only, beyond = conditions(map[YAML::Any.new("when")]?, label)
          team, approvals, supervisor, proof, agents = requirement(map[YAML::Any.new("require")]?, label)
          Rule.new(name, paths, tags, only, team, approvals, supervisor, proof,
            trust(map[YAML::Any.new("trust")]?, label, team, approvals), agents, beyond)
        end

        private def trust(node : YAML::Any?, label : String, team : String?, approvals : Int32) : Trust?
          return unless node
          if @repository
            problem "#{label}: a repository policy cannot relax a rule, so “trust” is only for the organization's policy"
            return
          end
          unless map = node.as_h?
            problem "“trust” of #{label} must be a mapping with “approvals” and “after”"
            return
          end
          keys(map, %w[approvals after], "“trust” of #{label}")
          problem "#{label} names a team, and a team's approvals are never relaxed: “trust” is for rules without one" if team
          given = map[YAML::Any.new("approvals")]?.try(&.as_i?)
          unless given && 0 <= given < approvals
            problem "“approvals” of “trust” of #{label} must be a number from 0 to #{approvals - 1}, fewer than the rule asks"
          end
          after = map[YAML::Any.new("after")]?.try(&.as_i?)
          problem "“after” of “trust” of #{label} must be a number from 1 to #{MAX_AFTER}" unless after && 1 <= after <= MAX_AFTER
          Trust.new(given, after) if given && after && !team && 0 <= given < approvals && 1 <= after <= MAX_AFTER
        end

        # `beyond_intent` only adds a condition, so a repository's policy may say it too.
        private def conditions(node : YAML::Any?, label : String) : {Array(String), Array(String), Array(String), Bool}
          none = [] of String
          return {none, none, none, false} unless node
          unless map = node.as_h?
            problem "“when” of #{label} must be a mapping"
            return {none, none, none, false}
          end
          keys(map, %w[paths tags only_tags beyond_intent], "“when” of #{label}")
          paths = strings(map[YAML::Any.new("paths")]?, "paths", label)
          problem "#{label} lists more than #{MAX_PATHS} paths" if paths.size > MAX_PATHS
          paths.each { |path| problem "#{label} has a path pattern that cannot be used: “#{path[0, 60]}”" unless Glob.valid?(path) }
          beyond = flag(map, "beyond_intent", "“when” of #{label}")
          {paths, tags(map[YAML::Any.new("tags")]?, "tags", label), tags(map[YAML::Any.new("only_tags")]?, "only_tags", label), beyond}
        end

        private def tags(node : YAML::Any?, key : String, label : String) : Array(String)
          found = strings(node, key, label)
          found.each do |tag|
            next if Semantic::Tag::ALL.includes?(tag)
            problem "#{label} names a tag that does not exist: “#{tag[0, 40]}”. The tags are #{Semantic::Tag::ALL.join(", ")}"
          end
          found
        end

        private def requirement(node : YAML::Any?, label : String) : {String?, Int32, Bool, Bool, Int32}
          unless map = node.try(&.as_h?)
            problem "#{label} needs a “require” mapping"
            return {nil, 1, false, false, 0}
          end
          keys(map, %w[team approvals supervisor_counts proof agent_review], "“require” of #{label}")
          team = nil
          if raw = map[YAML::Any.new("team")]?
            team = raw.as_s?.try(&.lchop('@'))
            unless team && team.matches?(TEAM)
              problem "“team” of #{label} must be a team's slug on GitHub, like sec-team"
              team = nil
            end
          end
          approvals = count(map[YAML::Any.new("approvals")]?, label, team ? 1 : 0)
          {team, approvals, flag(map, "supervisor_counts", label), flag(map, "proof", label),
           agent_review(map[YAML::Any.new("agent_review")]?, label, team, approvals)}
        end

        # How many of the rule's approvals reviewer agents may give. Only the organization says it, and never for a
        # team: a team's approvals mean that particular people looked.
        private def agent_review(node : YAML::Any?, label : String, team : String?, approvals : Int32) : Int32
          return 0 unless node
          if @repository
            problem "#{label}: a repository policy cannot let agents approve, so “agent_review” is only for the organization's policy"
            return 0
          end
          if team
            problem "#{label} names a team, and a team's approvals come from people: “agent_review” is for rules without one"
            return 0
          end
          given = node.as_i?
          unless given && 1 <= given <= approvals
            problem "“agent_review” of #{label} must be a number from 1 to #{Math.max(approvals, 1)}, at most the approvals the rule asks"
            return 0
          end
          given
        end

        private def flag(map : Hash(YAML::Any, YAML::Any), key : String, label : String) : Bool
          return false unless raw = map[YAML::Any.new(key)]?
          flag = raw.as_bool?
          problem "“#{key}” of #{label} must be true or false" if flag.nil?
          flag || false
        end

        private def count(node : YAML::Any?, label : String, least : Int32) : Int32
          return 1 unless node
          number = node.as_i?
          unless number && least <= number <= MAX_APPROVALS
            problem "“approvals” of #{label} must be a number from #{least} to #{MAX_APPROVALS}"
            return 1
          end
          number
        end

        private def strings(node : YAML::Any?, key : String, label : String) : Array(String)
          return [] of String unless node
          if single = node.as_s?
            return [single]
          end
          list = node.as_a?.try(&.compact_map(&.as_s?))
          unless list && list.size == node.as_a.size
            problem "“#{key}” of #{label} must be a list of text"
            return [] of String
          end
          list
        end

        private def keys(map : Hash(YAML::Any, YAML::Any), known : Array(String), where : String) : Nil
          map.each_key do |key|
            name = key.as_s? || key.raw.to_s
            problem "#{where} has a key Vintage does not know: “#{name[0, 40]}”" unless known.includes?(name)
          end
        end

        private def problem(text : String) : Nil
          @problems << text if @problems.size < 20
        end
      end
    end
  end
end
