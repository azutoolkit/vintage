module Vintage
  # Takes an agent's access away. Its reviews stay. Owners only.
  struct Agents::RevokeEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include AgentLookup

    post "/:org/settings/agents/:name/revoke"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      agent = agent!(organization)

      Agents::Registry.revoke(agent, user.handle)
      Session.session.flash["notice"] = "#{agent.name} can no longer connect. Its reviews are kept."
      Live.agents(organization.id.not_nil!)
      redirect to: agents_path(organization, agent.name), status: 303
    end
  end
end
