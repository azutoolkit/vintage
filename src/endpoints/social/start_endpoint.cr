module Vintage
  struct Social::StartEndpoint
    include Azu::Endpoint(Social::StartRequest, Azu::Response::Empty)

    get "/auth/:provider"

    # Sends the browser to the provider. Authly answers with the redirect itself.
    def call : Azu::Response::Empty
      provider = params["provider"]
      SocialAuth.ensure_provider
      unless Authly.config.social_providers.has_key?(provider)
        label = SocialAuth::LABELS[provider]? || "That"
        Session.session.flash["error"] = "#{label} sign-in is not set up"
        return redirect to: "/login", status: 303
      end

      Authly::SocialAuthHandler.handle_start(context, provider)
      Azu::Response::Empty.new
    end
  end
end
