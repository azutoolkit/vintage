module Vintage
  # For endpoints below `/:org`. Resolves the signed-in person and the organization in the path, and refuses
  # with a 404 when the person is not a member: an organization someone cannot see does not exist for them.
  module Tenancy
    include Authentication

    # The signed-in user, also set as the request's principal so `authorize` and `allowed?` can ask policies.
    private def viewer! : User
      user = current_user || raise Azu::Response::AuthenticationError.new("Sign in to continue", www_authenticate: nil)
      context.principal = Azu::Auth::Identity.new(user.id.to_s, user.handle, auth_scheme: :cookie,
        auth_provider: "github", social_uid: user.github_id.try(&.to_s))
      user
    end

    # The organization named in the path, for a member. Call `viewer!` first.
    private def organization! : Organization
      organization = Organization.find_by(slug: params["org"].to_s.downcase)
      authorize organization, OrganizationPolicy, :show?, hide: true
    end

    private def organization_admin?(organization : Organization) : Bool
      allowed?(organization, OrganizationPolicy, :admin?)
    end
  end
end
