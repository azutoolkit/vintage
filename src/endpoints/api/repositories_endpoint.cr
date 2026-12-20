module Vintage
  struct Api::RepositoriesEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Agents::Views::Repositories))
    include AgentAccess

    get "/api/v1/repositories"
    summary "The repositories the agent may open reviews in"
    mcp_tool "vintage_list_repositories", title: "List repositories", open_world: false,
      description: "The repositories you may open reviews in, with their default branch and whether Vintage lands changes there. Call this first when you do not know the repository's exact name."

    def call : Azu::Response::Json(Agents::Views::Repositories)
      Azu::Response::Json.new(answering { operations.repositories })
    end
  end
end
