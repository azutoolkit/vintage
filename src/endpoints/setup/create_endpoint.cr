module Vintage
  # Step one of first-run setup: checks who is asking, then hands the browser a state for GitHub's manifest flow.
  struct Setup::CreateEndpoint
    include Azu::Endpoint(Setup::CreateRequest, Azu::Response::Empty)

    post "/setup"

    def call : Azu::Response::Empty
      AuthThrottle.address.attempt!(AuthThrottle.client_address(context.request))
      return back("The GitHub App already exists.") if GitHub::Credentials.configured?

      owner = create_request.owner.strip.lchop('@')
      return back("Setup is closed until #{Setup::Access::CODE} is set on the server.") unless Setup::Access.open?
      return back("That setup code is not right.") unless Setup::Access.allowed?(create_request.code)
      unless owner.empty? || GitHub::Manifest.valid_login?(owner)
        return back("That is not a GitHub organization name. Use the name from its address, such as acme.")
      end

      context.response.cookies << Setup::State.cookie(Setup::State.issue)
      redirect to: "/setup/github?#{URI::Params.encode({"owner" => owner})}", status: 303
    end

    private def back(message : String) : Azu::Response::Empty
      Session.session.flash["error"] = message
      redirect to: "/setup", status: 303
    end
  end
end
