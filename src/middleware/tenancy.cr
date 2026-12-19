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

    # What the viewer may do in the organization's repositories (asked of GitHub, remembered for a while).
    private def access(organization : Organization, user : User) : Repositories::Access
      Repositories::Access.for(organization, user)
    end

    # The shell of an organization page, with the number of open reviews the viewer can read.
    private def shell(user : User, organization : Organization, section : String, access : Repositories::Access) : Shell::Data
      Shell.data(user, csrf_tag, organization, section, Reviews::Listing.new(organization, access).open_count)
    end

    # The review numbered in the path and its repository. A review in a repository the viewer cannot read is
    # answered like one that does not exist.
    private def review!(organization : Organization, access : Repositories::Access) : {Review, Repository}
      number = params["number"].to_s.to_i?
      review = number ? Review.find_by(organization_id: organization.id.not_nil!, number: number) : nil
      repository = review.try { |found| Repository.find?(found.repository_id) }
      not_found! unless review && repository && access.read?(repository)
      {review, repository}
    end
  end
end
