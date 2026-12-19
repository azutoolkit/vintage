module Vintage
  # Where GitHub sends an owner after installing the app or changing its repositories. The `installation`
  # webhook starts the sync too; this covers a server GitHub's webhooks cannot reach yet.
  struct Setup::InstalledEndpoint
    include Azu::Endpoint(Setup::InstalledRequest, Azu::Response::Empty)
    include Authentication

    get "/setup/installed"

    def call : Azu::Response::Empty
      AuthThrottle.address.attempt!(AuthThrottle.client_address(context.request))
      installation_id = installed_request.installation_id.to_i64?
      if installation_id && installation_id > 0 && GitHub::Credentials.configured?
        begin
          Background.sync_installation(installation_id)
        rescue ex : GitHub::Error
          Log.warn { "setup: installation #{installation_id} could not be read (GitHub answered #{ex.http_status})" }
        end
      end

      if current_user
        redirect to: "/orgs?all=1", status: 303
      else
        Session.session.flash["notice"] = "Vintage is installed. Sign in with GitHub to open your organization."
        redirect to: "/login", status: 303
      end
    end
  end
end
