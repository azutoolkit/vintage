module Vintage
  # Changes an agent's supervisor and repositories. Owners only.
  struct Agents::UpdateEndpoint
    include Azu::Endpoint(Agents::SaveRequest, Azu::Response::Empty)
    include Tenancy
    include AgentLookup

    post "/:org/settings/agents/:name"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      agent = agent!(organization)

      begin
        Agents::Registry.update(agent, user.handle, supervisor!(organization, save_request.supervisor), chosen(save_request))
        Live.agents(organization.id.not_nil!)
        Session.session.flash["notice"] = "#{agent.name} was updated."
      rescue ex : Agents::Refused
        Session.session.flash["error"] = ex.message || "Nothing was changed."
      end
      redirect to: agents_path(organization, agent.name), status: 303
    end
  end
end
