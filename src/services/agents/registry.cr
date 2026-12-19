module Vintage
  module Agents
    # What an agent was asked to do cannot be done as asked. `message` is written for the agent to read.
    class Refused < Exception
    end

    # The thing the agent named does not exist, or is not the agent's to see.
    class Missing < Exception
    end

    # Makes agents, hands out their tokens and says which repositories they may use.
    module Registry
      NAME = /\A[a-z0-9][a-z0-9-]{1,38}\z/
      MAX  = 100
      # The most repositories one agent can be limited to; with more, give it all of them.
      MAX_REPOSITORIES = 500
      TOUCH            = 20.seconds
      CLIENT           = 80
      RESERVED         = %w[vintage admin system github]

      # A new agent and its token. The token is returned here and nowhere else.
      record Created, agent : Agent, token : String

      def self.create(organization : Organization, by : String, name : String, supervisor : Membership,
                      repository_ids : Array(Int64)? = nil) : Created
        name = name.strip.downcase
        organization_id = organization.id.not_nil!
        raise Refused.new("Name the agent with 2 to 39 lowercase letters, digits or hyphens, starting with a letter or digit") unless name.matches?(NAME)
        raise Refused.new("“#{name}” is reserved. Choose another name.") if RESERVED.includes?(name)
        raise Refused.new("#{organization.login} already has an agent named #{name}") if Agent.where(organization_id: organization_id, name: name).exists?
        raise Refused.new("#{organization.login} has #{MAX} agents, which is the most it can have") if Agent.where(organization_id: organization_id).count >= MAX
        raise Refused.new("@#{supervisor.login} is not a member of #{organization.login}") unless supervisor.organization_id == organization_id

        token = Token.generate
        agent = VintageDB.transaction do
          made = Agent.new(organization_id, name, supervisor.github_user_id, supervisor.login, Token.digest(token), Token.hint(token), by)
          made.all_repositories = repository_ids.nil?
          made.save!
          allow(made, organization_id, repository_ids) if repository_ids
          made
        end.as(Agent)
        Log.info { "agents: #{by} made #{name} in #{organization.login}, supervised by @#{supervisor.login}" }
        Created.new(agent, token)
      end

      # Changes who supervises the agent and which repositories it may use (`nil` for all of them).
      def self.update(agent : Agent, by : String, supervisor : Membership, repository_ids : Array(Int64)?) : Nil
        raise Refused.new("@#{supervisor.login} is not a member of this organization") unless supervisor.organization_id == agent.organization_id
        VintageDB.transaction do
          Agent.where(id: agent.id.not_nil!).update_all(supervisor_github_id: supervisor.github_user_id,
            supervisor_login: supervisor.login, all_repositories: repository_ids.nil?, updated_at: Time.utc)
          AgentRepository.where(agent_id: agent.id.not_nil!).delete_all
          allow(agent, agent.organization_id, repository_ids) if repository_ids
        end
        Log.info { "agents: #{by} changed #{agent.name}: supervised by @#{supervisor.login}, #{repository_ids ? "#{repository_ids.size} repositories" : "all repositories"}" }
      end

      # A new token for the agent; the old one stops working at once.
      def self.rotate(agent : Agent, by : String) : String
        token = Token.generate
        Agent.where(id: agent.id.not_nil!).update_all(token_digest: Token.digest(token), token_hint: Token.hint(token),
          state: Agent::ACTIVE, revoked_at: nil, updated_at: Time.utc)
        Log.info { "agents: #{by} replaced the token of #{agent.name}" }
        token
      end

      def self.revoke(agent : Agent, by : String) : Nil
        Agent.where(id: agent.id.not_nil!).update_all(state: Agent::REVOKED, revoked_at: Time.utc, updated_at: Time.utc)
        Log.info { "agents: #{by} revoked #{agent.name}" }
      end

      # The active agent `token` belongs to.
      def self.authenticate(token : String) : Agent?
        return unless Token.shaped?(token)
        agent = Agent.find_by(token_digest: Token.digest(token))
        agent if agent && agent.active?
      end

      # Notes that the agent called. Written at most every `TOUCH`, so a busy agent costs no write per call.
      def self.seen(agent : Agent, client : String? = nil, now : Time = Time.utc) : Nil
        fresh = agent.last_seen_at.try { |seen| now - seen < TOUCH } || false
        named = client.try { |text| text.gsub(/[^\x20-\x7e]/, "").strip[0, CLIENT].presence }
        return if fresh && (named.nil? || named == agent.client)
        first = agent.last_seen_at.nil?
        agent.last_seen_at = now
        agent.client = named if named
        if named
          Agent.where(id: agent.id.not_nil!).update_all(last_seen_at: now, client: named)
        else
          Agent.where(id: agent.id.not_nil!).update_all(last_seen_at: now)
        end
        Live.agents(agent.organization_id) if first
      end

      # The repositories the agent may use, by name.
      def self.repositories(agent : Agent) : Array(Repository)
        scope = Repository.where(organization_id: agent.organization_id, state: Repository::ACTIVE)
        unless agent.all_repositories
          ids = AgentRepository.where(agent_id: agent.id.not_nil!).all.map(&.repository_id)
          return [] of Repository if ids.empty?
          scope = scope.where(id: ids)
        end
        scope.order(full_name: :asc).all
      end

      def self.may_use?(agent : Agent, repository : Repository) : Bool
        return false unless repository.organization_id == agent.organization_id && repository.state == Repository::ACTIVE
        agent.all_repositories || AgentRepository.where(agent_id: agent.id.not_nil!, repository_id: repository.id.not_nil!).exists?
      end

      # The GitHub ids of the people supervising the agents that opened `reviews`, by review id. Their approval
      # does not count for a team on those reviews.
      def self.supervisors(reviews : Array(Review)) : Hash(Int64, Int64)
        ids = reviews.compact_map(&.agent_id).uniq
        return {} of Int64 => Int64 if ids.empty?
        by_agent = Agent.where(id: ids).all.to_h { |agent| {agent.id.not_nil!, agent.supervisor_github_id} }
        reviews.compact_map do |review|
          review.agent_id.try { |agent| by_agent[agent]?.try { |supervisor| {review.id.not_nil!, supervisor} } }
        end.to_h
      end

      private def self.allow(agent : Agent, organization_id : Int64, repository_ids : Array(Int64)) : Nil
        raise Refused.new("Choose at least one repository, or give the agent all of them") if repository_ids.empty?
        raise Refused.new("Choose at most #{MAX_REPOSITORIES} repositories, or give the agent all of them") if repository_ids.size > MAX_REPOSITORIES
        known = Repository.where(organization_id: organization_id, state: Repository::ACTIVE, id: repository_ids.uniq).all
        raise Refused.new("One of the chosen repositories is not in this organization") unless known.size == repository_ids.uniq.size
        known.each { |repository| AgentRepository.new(agent.id.not_nil!, repository.id.not_nil!).save! }
      end
    end
  end
end
