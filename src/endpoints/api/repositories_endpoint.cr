module Vintage
  struct Api::RepositoriesEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Agents::Views::Repositories))
    include AgentAccess

    get "/api/v1/repositories"
    summary "The repositories the agent may open reviews in"

    def call : Azu::Response::Json(Agents::Views::Repositories)
      Azu::Response::Json.new(answering { operations.repositories })
    end
  end
end
