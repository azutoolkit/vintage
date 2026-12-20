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

    private def row(repository : Repository) : Hash(String, String | Bool | Int64)
      names = repository.required_check_names
      waits = if !repository.waits_for_checks?
                "Lands without waiting for checks"
              elsif names.empty?
                "Waits for every check that reports"
              else
                "Waits for #{names.join(", ")}"
              end
      {
        "id"           => repository.id.not_nil!,
        "name"         => repository.name,
        "full_name"    => repository.full_name,
        "branch"       => repository.default_branch,
        "meta"         => "#{repository.visibility} · #{repository.default_branch}#{repository.archived ? " · archived" : ""}",
        "landing"      => repository.landing_enabled,
        "archived"     => repository.archived,
        "waits"        => waits,
        "checks"       => repository.waits_for_checks?,
        "required"     => repository.required_checks,
        "bisect"       => repository.bisect_enabled,
        "action"       => "/#{@organization.slug}/settings/repositories/#{repository.name}/landing",
        "pulls"        => repository.pull_requests,
        "pulls_action" => "/#{@organization.slug}/settings/repositories/#{repository.name}/pull-requests",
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
