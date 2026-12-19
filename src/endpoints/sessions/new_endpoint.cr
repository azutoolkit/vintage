module Vintage
  struct Sessions::NewEndpoint
    include Azu::Endpoint(Sessions::NewRequest, Sessions::NewPage)
    include Authentication

    get "/login"

    def call : Sessions::NewPage
      Sessions::NewPage.new(csrf_tag, flash_messages, Vintage.local_accounts?, GitHub::Credentials.configured?)
    end
  end
end
