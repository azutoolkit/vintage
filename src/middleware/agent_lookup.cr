module Vintage
  # For the endpoints of Settings, Agents: the agent named in the path, and what a form chose.
  module AgentLookup
    private def agent!(organization : Organization) : Agent
      Agent.find_by(organization_id: organization.id.not_nil!, name: params["name"].to_s.downcase) || not_found!
    end

    private def agents_path(organization : Organization, agent : String? = nil) : String
      path = "/#{organization.slug}/settings/agents"
      agent ? "#{path}?agent=#{URI.encode_www_form(agent)}" : path
    end

    private def supervisor!(organization : Organization, login : String) : Membership
      Membership.find_by(organization_id: organization.id.not_nil!, login: login.strip.lchop('@')) ||
        raise Agents::Refused.new("Choose a member of #{organization.login} to supervise the agent")
    end

    # The repositories ticked in the form, nil for every repository. The boxes share one name, and a request
    # struct is given a repeated field once, so they are read from the form itself; the registry then checks
    # each id against the organization.
    private def chosen(input : Agents::SaveRequest) : Array(Int64)?
      return if input.scope != "some"
      params.fetch_all("repositories").first(Agents::Registry::MAX_REPOSITORIES + 1).compact_map(&.to_i64?)
    end
  end
end
