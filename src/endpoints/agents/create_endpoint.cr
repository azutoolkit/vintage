module Vintage
  # Makes an agent. Owners only. The token goes to the next page once and is not kept.
  struct Agents::CreateEndpoint
    include Azu::Endpoint(Agents::SaveRequest, Azu::Response::Empty)
    include Tenancy
    include AgentLookup

    post "/:org/settings/agents"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?

      created = Agents::Registry.create(organization, user.handle, save_request.name,
        supervisor!(organization, save_request.supervisor), chosen(save_request))
      Session.session.flash["agent_token"] = created.token
      Live.agents(organization.id.not_nil!)
      redirect to: agents_path(organization, created.agent.name), status: 303
    rescue ex : Agents::Refused
      Session.session.flash["error"] = ex.message || "The agent was not made."
      redirect to: agents_path(organization!, "new"), status: 303
    end
  end
end
