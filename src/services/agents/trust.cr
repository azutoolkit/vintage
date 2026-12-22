module Vintage
  module Agents
    # Earned autonomy: how far an agent has come towards the trust a policy rule offers, and the strikes that take
    # it away. An agent earns trust by landing proved changes that stay landed. Each strike (a revert of one of
    # its landed changes, a red default branch on a commit it landed alone, a person withdrawing it) starts the
    # count again. This module is the only one that decides trust or writes a strike.
    module Trust
      # Where one agent stands. `earned` counts its proved changes landed after `last_strike`.
      record Record, agent_id : Int64, earned : Int32, last_strike : AgentStrike?, latest_review_id : Int64? do
        def trusted?(after : Int32) : Bool
          earned >= after
        end

        def self.none(agent_id : Int64) : Record
          new(agent_id, 0, nil, nil)
        end
      end

      # The record of each agent in `agent_ids`, by agent id.
      def self.for(agent_ids : Array(Int64)) : Hash(Int64, Record)
        ids = agent_ids.uniq
        result = {} of Int64 => Record
        return result if ids.empty?

        strikes = {} of Int64 => AgentStrike
        AgentStrike.where(agent_id: ids).order(id: :desc).all.each { |strike| strikes[strike.agent_id] ||= strike }
        agent_of = Review.where(agent_id: ids).all.to_h { |review| {review.id.not_nil!, review.agent_id.not_nil!} }
        entries = agent_of.empty? ? [] of LandingEntry : LandingEntry.where(review_id: agent_of.keys, state: LandingEntry::LANDED).all
        proved = entries.empty? ? Set(Int64).new : Proof.where(revision_id: entries.map(&.revision_id), state: Proof::PROVED).all.map(&.revision_id).to_set

        earned = Hash(Int64, Int32).new(0)
        latest = {} of Int64 => LandingEntry
        entries.each do |entry|
          agent = agent_of[entry.review_id]
          current = latest[agent]?
          latest[agent] = entry if current.nil? || current.id.not_nil! < entry.id.not_nil!
          next unless proved.includes?(entry.revision_id)
          strike = strikes[agent]?
          next if strike && !after?(entry, strike)
          earned[agent] += 1
        end
        ids.each { |id| result[id] = Record.new(id, earned[id], strikes[id]?, latest[id]?.try(&.review_id)) }
        result
      end

      # The organization's rule that offers trust, when its policy has one: the first, as the engine reads them.
      def self.offer(organization : Organization) : Policy::Rule?
        Policy::Document.parse(organization.policy).rules.find(&.trust)
      rescue Policy::Invalid
        nil
      end

      # The newest strikes against an agent.
      def self.strikes(agent_id : Int64, limit : Int32 = 5) : Array(AgentStrike)
        AgentStrike.where(agent_id: agent_id).order(id: :desc).limit(limit).all
      end

      def self.of(agent_id : Int64) : Record
        self.for([agent_id])[agent_id]? || Record.none(agent_id)
      end

      # Whether a review's revision gets the relaxed count of the policy's trust rule: the policy offers trust, the
      # review is an agent's, the revision is proved, not of high risk and does nothing beyond what its review says
      # (`Intent`), and the agent has earned it.
      def self.applies?(requirements : Policy::Requirements, review : Review, revision : Revision, proven : Policy::Status::Proven,
                        records : Hash(Int64, Record)) : Bool
        trust = requirements.trust || return false
        agent = review.agent_id || return false
        return false unless proven.proved?
        return false if Semantic::Risk.from(revision.risk).high? || revision.risk.nil?
        # A change that does more than its review says has not earned the shortcut.
        return false if Intent.beyond?(revision)
        return false unless records[agent]?.try(&.trusted?(trust.after))
        # Nor has what a person wrote into it.
        !Conflicts::Draft.typed?(review)
      end

      # A landed review that reverts a commit: strikes the agent whose change that commit landed.
      def self.reverted(repository : Repository, revert : Review) : Nil
        prefix = revert.source_ref.try(&.lchop?(Landing::Revert::PREFIX)) || return
        return unless Git.sha?(prefix)
        entry = LandingEntry.where(repository_id: repository.id.not_nil!, state: LandingEntry::LANDED).order(id: :desc).limit(500).all
          .find { |candidate| candidate.landed_sha.try(&.starts_with?(prefix)) } || return
        review = Review.find?(entry.review_id) || return
        strike(review, AgentStrike::REVERT, entry.landed_sha)
      end

      # The default branch failed a check on `sha`: strikes the agent whose change landed there, when it landed
      # alone. A change landed in a batch shares the blame with the others, so nobody is struck.
      def self.red(repository : Repository, sha : String) : Nil
        entry = LandingEntry.where(repository_id: repository.id.not_nil!, landed_sha: sha, state: LandingEntry::LANDED).order(id: :desc).first? || return
        if batch = entry.batch_id
          return if LandingEntry.where(batch_id: batch).count > 1
        end
        review = Review.find?(entry.review_id) || return
        strike(review, AgentStrike::RED, sha)
      end

      # A person takes the trust away. Nothing happens for an agent that has none to lose.
      def self.withdraw(agent : Agent, by : String) : AgentStrike
        record = of(agent.id.not_nil!)
        strike = AgentStrike.new(agent.organization_id, agent.id.not_nil!, AgentStrike::WITHDRAWN, record.latest_review_id, by_login: by)
        strike.save!
        record.latest_review_id.try { |id| Review.find?(id) }.try { |review| Notify.trust_lost(agent, strike, review) } if record.earned > 0
        strike
      end

      private def self.strike(review : Review, kind : String, sha : String?) : Nil
        agent = review.agent_id.try { |id| Agent.find?(id) } || return
        strike = AgentStrike.new(agent.organization_id, agent.id.not_nil!, kind, review.id, sha)
        strike.save!
        Notify.trust_lost(agent, strike, review)
      end

      private def self.after?(entry : LandingEntry, strike : AgentStrike) : Bool
        finished = entry.finished_at || entry.updated_at || return false
        struck = strike.created_at || return true
        finished > struck
      end
    end
  end
end
