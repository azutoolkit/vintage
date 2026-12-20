module Vintage
  # How one repository lands: whether Vintage moves its default branch, and what it waits for. Owners only.
  struct Repositories::LandingEndpoint
    include Azu::Endpoint(Repositories::LandingRequest, Azu::Response::Empty)
    include Tenancy

    MAX_CHECKS = 20

    post "/:org/settings/repositories/:repo/landing"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: params["repo"].to_s, state: Repository::ACTIVE)
      not_found! unless repository

      names = landing_request.required_checks.lines.map(&.strip).reject(&.empty?).uniq
      if repository.archived
        Session.session.flash["error"] = "#{repository.full_name} is archived on GitHub, so nothing can land on it."
      elsif names.size > MAX_CHECKS
        Session.session.flash["error"] = "Name at most #{MAX_CHECKS} checks."
      else
        repository.landing_enabled = landing_request.landing == "on"
        repository.ci_mode = landing_request.ci
        repository.bisect_enabled = landing_request.bisect == "on"
        repository.required_checks = names.join("\n")
        repository.save!
        Live.landing(repository)
        Background.land(repository.id.not_nil!) if repository.landing_enabled
        Session.session.flash["notice"] = repository.landing_enabled ? "#{repository.full_name} lands through Vintage." : "Landing is off for #{repository.full_name}."
      end
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end
  end
end
