module Vintage
  # Sets the organization's model and API key for the model check. Owners only. The key is kept sealed and
  # never shown again.
  struct Repositories::ModelKeyEndpoint
    include Azu::Endpoint(Repositories::ModelKeyRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/model-check"

    def call : Azu::Response::Empty
      viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      provider = Invariants::Providers.find(model_key_request.provider)
      model = model_key_request.model.strip
      key = model_key_request.key.strip
      if problem = Invariants::Config.problem(provider, model, key)
        Session.session.flash["error"] = problem
      elsif provider
        Invariants::Config.set(organization, provider, model, key)
        Session.session.flash["notice"] = "Key saved for #{provider.name}. Switch the model check on for the repositories that should use it."
      end
      redirect to: "/#{organization.slug}/settings/repositories", status: 303
    end
  end
end
