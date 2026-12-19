module Vintage
  struct Social::CallbackEndpoint
    include Azu::Endpoint(Social::CallbackRequest, Azu::Response::Empty)

    get "/auth/:provider/callback"

    # Authly checks the state, the browser the flow started in and the provider's answer, then calls
    # `SocialAuth.subject` and `SocialAuth.sign_in` (src/services/social_auth.cr). A flow it refuses
    # gets its JSON error.
    def call : Azu::Response::Empty
      SocialAuth.ensure_provider
      Authly::SocialAuthHandler.handle_callback(context, params["provider"])
      Azu::Response::Empty.new
    end
  end
end
