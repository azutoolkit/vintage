module Vintage
  # Marks everything the viewer was told in this organization as read.
  struct Notifications::ReadEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/for-you/read"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      Notify.read(organization, user.github_id)
      redirect to: "/#{organization.slug}/for-you", status: 303
    end
  end
end
