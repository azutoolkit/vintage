module Vintage
  struct Api::SearchEndpoint
    include Azu::Endpoint(Api::SearchRequest, Azu::Response::Json(Agents::Views::Search))
    include AgentAccess

    get "/api/v1/search"
    summary "Search the code of the agent's repositories"
    mcp_tool "vintage_search_code", title: "Search code", open_world: false, read_only: true, idempotent: true,
      description: "Find text in the code of your repositories: each matching line with its number and the line before and after it (`match` is false for those). Searches every repository you were given at its default branch, or one with `repository`; with `review`, that review's repository as its latest revision leaves it, so you can find the callers of what a change touches. `path` narrows by a glob. At most 200 matching lines come back for a repository (`cut` says there were more) and 20 repositories are searched (`not_searched` names the rest)."

    def call : Azu::Response::Json(Agents::Views::Search)
      asked = search_request
      Azu::Response::Json.new(answering do
        operations.search(asked.query, asked.repository, asked.path, asked.review, asked.regex, asked.match_case, asked.word)
      end)
    end
  end
end
