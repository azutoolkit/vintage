module Vintage
  # Whether one repository's new revisions are read by a model against its `INVARIANTS.md`. Owners only: it
  # sends the repository's diffs to the provider the organization chose.
  struct Repositories::ModelCheckEndpoint
    include Azu::Endpoint(Repositories::ModelCheckRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/repositories/:repo/model-check"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      repository = Repository.find_by(organization_id: organization.id.not_nil!, name: params["repo"].to_s, state: Repository::ACTIVE)
      not_found! unless repository

      wanted = model_check_request.check == "on"
      if wanted && !Invariants::Config.set?(organization)
        Session.session.flash["error"] = "Save a model key first: without one nothing can be read."
      else
        Repository.where(id: repository.id.not_nil!).update_all(model_check: wanted, updated_at: Time.utc)
        Session.session.flash["notice"] = if wanted
                                            "New revisions of #{repository.full_name} are read against #{Invariants::FILE}."
                                          else
                                            "#{repository.full_name} is no longer sent to a model."
                                          end
      end
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end
  end
end
