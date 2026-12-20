module Vintage
  # Takes away the trust an agent has earned: its changes need their usual approvals until it earns it again.
  # Owners and the agent's supervisor.
  struct Agents::WithdrawTrustEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include AgentLookup

    post "/:org/settings/agents/:name/trust/withdraw"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      agent = agent!(organization)
      unless organization_admin?(organization) || (!user.github_id.nil? && user.github_id == agent.supervisor_github_id)
        forbidden!
      end

      Agents::Trust.withdraw(agent, user.handle.lchop('@'))
      Session.session.flash["notice"] = "#{agent.name} no longer has the trust it earned. Its changes need their usual approvals until it earns it again."
      Live.agents(organization.id.not_nil!)
      redirect to: agents_path(organization, agent.name), status: 303
    end
  end
end
