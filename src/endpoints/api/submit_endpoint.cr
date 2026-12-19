module Vintage
  struct Api::SubmitEndpoint
    include Azu::Endpoint(Api::SubmitRequest, Azu::Response::Json(Agents::Views::Submitted))
    include AgentAccess

    post "/api/v1/changesets"
    summary "Open a review for a pushed branch or commit, or add a revision to one"
    success_status 201

    def call : Azu::Response::Json(Agents::Views::Submitted)
      input = submit_request
      claims = input.claims.map { |claim| Reviews::Claims::Input.new(claim.text, claim.path, claim.line) }
      submitted = answering do
        operations.submit(input.repository, input.head, input.title, input.intent, input.why, claims, input.base,
          input.review, input.answers)
      end
      status 201
      Azu::Response::Json.new(submitted)
    end
  end
end
