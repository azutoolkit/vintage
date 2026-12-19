module Vintage
  # GitHub sends the browser here after the app was created. The one-time code is exchanged for the app's id,
  # key and secrets, which are stored sealed; the browser goes on to install the app.
  struct Setup::CallbackEndpoint
    include Azu::Endpoint(Setup::CallbackRequest, Azu::Response::Empty)

    get "/setup/github/callback"

    def call : Azu::Response::Empty
      AuthThrottle.address.attempt!(AuthThrottle.client_address(context.request))
      cookie = context.request.cookies[Setup::State::COOKIE]?.try(&.value)
      context.response.cookies << Setup::State.clear

      return back("The GitHub App already exists.") if GitHub::Credentials.configured?
      unless Setup::State.valid?(callback_request.state, cookie) && !callback_request.code.empty?
        return back("That link from GitHub was not started in this browser, or it is older than an hour. Start again.")
      end

      registration = GitHub.api.convert_manifest(callback_request.code)
      credentials = GitHub::Credentials.store(registration)
      SocialAuth.ensure_provider
      Log.info { "setup: the GitHub App #{credentials.slug} was created" }
      redirect to: GitHub::Manifest.install_url(credentials.slug), status: 303
    rescue ex : GitHub::Error
      Log.warn { "setup: GitHub answered #{ex.http_status} to the manifest code" }
      back("GitHub did not hand over the app (it answered #{ex.http_status}). Its link works once and for an hour. Start again.")
    end

    private def back(message : String) : Azu::Response::Empty
      Session.session.flash["error"] = message
      redirect to: "/setup", status: 303
    end
  end
end
