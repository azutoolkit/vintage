module Vintage
  struct Registrations::NewEndpoint
    include Azu::Endpoint(Registrations::NewRequest, Registrations::NewPage)
    include Authentication

    get "/register"

    def call : Registrations::NewPage
      raise Azu::Response::NotFound.new(context.request.path) unless Vintage.local_accounts?
      Registrations::NewPage.new(csrf_tag, flash_messages)
    end
  end
end
