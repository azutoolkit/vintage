module Vintage
  # Closes a thread: the point was dealt with.
  struct Threads::ResolveEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy
    include ThreadLookup

    post "/:org/reviews/:number/threads/:thread/resolve"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      thread = thread!(review)

      if Threads.may_resolve?(thread, review, user, access.write?(repository))
        Threads.resolve(review, thread, user.handle.lchop('@'))
      else
        Session.session.flash["error"] = "Only whoever started the thread, the review's author or someone with write access can do that."
      end
      redirect to: thread_path(organization, review, thread), status: 303
    end
  end
end
