module Vintage
  # Settings, Agents: the organization's agents, and for one of them how to connect it. Every member can
  # read the list; owners make and change agents.
  struct Agents::IndexEndpoint
    include Azu::Endpoint(Agents::IndexRequest, Agents::IndexPage)
    include Tenancy

    get "/:org/settings/agents"

    def call : Agents::IndexPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      live = !index_request.live.empty?
      # A token is shown on the first page after it was made, and never again.
      token = live ? nil : Session.session.flash["agent_token"]?
      Agents::IndexPage.new(shell(user, organization, "settings", access), organization, organization_admin?(organization),
        index_request.agent.downcase, token, live ? {} of String => String : flash_messages, user.github_id)
    end
  end
end
