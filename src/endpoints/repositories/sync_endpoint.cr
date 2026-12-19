module Vintage
  # "Sync now": reads the organization's repositories, members and teams from GitHub again. Owners only.
  struct Repositories::SyncEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/repositories/sync"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?

      start(organization).each { |kind, message| Session.session.flash[kind] = message }
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end

    private def start(organization : Organization) : Hash(String, String)
      unless installation_id = organization.installation_id
        return {"error" => "This organization has no installation of the GitHub App to read from."}
      end

      Background.sync_installation(installation_id)
      {"notice" => "Sync started. Changes on GitHub show up here in a moment."}
    rescue ex : GitHub::Error
      Log.warn { "sync: installation #{organization.installation_id} could not be read (GitHub answered #{ex.http_status})" }
      {"error" => "GitHub could not be read (it answered #{ex.http_status}). Nothing was changed; try again in a moment."}
    end
  end
end
