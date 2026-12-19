module Vintage
  struct Repositories::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repositories : Array(Repository),
                   @admin : Bool, @messages : Hash(String, String))
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "repositories"     => @repositories.map { |repository| row(repository) },
        "admin"            => @admin,
        "messages"         => @messages,
        "synced_at"        => @organization.synced_at,
        "suspended"        => @organization.state == Organization::SUSPENDED,
        "installation_url" => installation_url,
      })
    end

    private def row(repository : Repository) : Hash(String, String | Bool)
      {
        "full_name" => repository.full_name,
        "meta"      => "#{repository.visibility} · #{repository.default_branch}#{repository.archived ? " · archived" : ""}",
        "landing"   => repository.landing_enabled,
        "archived"  => repository.archived,
      }
    end

    # Where the organization's owners choose which repositories the app can see.
    private def installation_url : String?
      return unless id = @organization.installation_id
      if @organization.account_type == "Organization"
        "#{GitHub::WEB_URL}/organizations/#{URI.encode_path_segment(@organization.login)}/settings/installations/#{id}"
      else
        "#{GitHub::WEB_URL}/settings/installations/#{id}"
      end
    end
  end
end
