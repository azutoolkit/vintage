module Vintage
  # Replaces an agent's token: the old one stops working at once, the new one is shown once. Owners only.
  struct Agents::RotateEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include AgentLookup

    post "/:org/settings/agents/:name/token"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      agent = agent!(organization)

      Session.session.flash["agent_token"] = Agents::Registry.rotate(agent, user.handle)
      Session.session.flash["notice"] = "#{agent.name} has a new token. The old one no longer works."
      Live.agents(organization.id.not_nil!)
      redirect to: agents_path(organization, agent.name), status: 303
    end
  end
end
