module Vintage
  # What the viewer was told in this organization: reviews waiting for them, and what became of their own.
  struct Notifications::IndexEndpoint
    include Azu::Endpoint(NoInput, Notifications::IndexPage)
    include Tenancy

    get "/:org/for-you"

    def call : Notifications::IndexPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      rows = user.github_id.try { |id| Notify.for(organization, id) } || [] of Notification
      Notifications::IndexPage.new(shell(user, organization, "for-you", access), organization, rows,
        !user.github_id.nil?, flash_messages, Repositories::Visibility.for(organization, user))
    end
  end
end
