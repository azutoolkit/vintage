module Vintage
  # Forgets the organization's model key and switches the model check off for every repository. Owners only.
  struct Repositories::ModelKeyRemoveEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/model-check/remove"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      Invariants::Config.remove(organization)
      Session.session.flash["notice"] = "Key removed. No change is sent to a model any more."
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end
  end
end
