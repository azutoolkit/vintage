module Vintage
  # Throws away an unsaved draft of the policy and shows the saved one again.
  struct Policies::DiscardEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/policy/discard"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?
      Policy::Draft.clear(organization, user)
      redirect to: "/#{organization.slug}/settings/policy", status: 303
    end
  end
end
