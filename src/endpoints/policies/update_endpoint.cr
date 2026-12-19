module Vintage
  # Saves the organization's default policy. Owners only. A policy with problems is not saved.
  struct Policies::UpdateEndpoint
    include Azu::Endpoint(Policies::UpdateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/settings/policy"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      authorize organization, OrganizationPolicy, :admin?

      text = update_request.policy.gsub("\r\n", "\n")
      begin
        Policy::Document.parse(text)
        Organization.where(id: organization.id.not_nil!).update_all(policy: text.strip.empty? ? nil : text, updated_at: Time.utc)
        Policy::Draft.clear(organization, user)
        Log.info { "policy: #{user.handle} changed the default policy of #{organization.login}" }
        Session.session.flash["notice"] = "Policy saved. Open reviews are judged by it from now on."
      rescue ex : Policy::Invalid
        Policy::Draft.keep(organization, user, text)
        Session.session.flash["error"] = "The policy was not saved. Fix what is listed below and save again."
      end
      redirect to: "/#{organization.slug}/settings/policy", status: 303
    end
  end
end
