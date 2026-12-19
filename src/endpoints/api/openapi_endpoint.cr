module Vintage
  # The description of the agent API. Public: it says what exists, and nothing about any organization.
  struct Api::OpenapiEndpoint
    include Azu::Endpoint(NoInput, Api::Document)

    get "/api/v1/openapi.json"

    def call : Api::Document
      content_type "application/json"
      header "Cache-Control", "public, max-age=300"
      Api::Document.new(Api::Description.json)
    end
  end
end
