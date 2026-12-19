module Vintage
  # `/acme` is the organization's inbox.
  struct Organizations::ShowEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    get "/:org"

    def call : Azu::Response::Empty
      viewer!
      redirect to: "/#{organization!.slug}/inbox", status: 303
    end
  end
end
