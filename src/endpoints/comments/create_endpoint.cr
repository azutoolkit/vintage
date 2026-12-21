module Vintage
  # Replies in a thread.
  struct Comments::CreateEndpoint
    include Azu::Endpoint(Comments::CreateRequest, Azu::Response::Empty)
    include Tenancy
    include ThreadLookup

    post "/:org/reviews/:number/threads/:thread/comments"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      thread = thread!(review)
      instruct = create_request.mode == "instruct"

      if instruct && (refusal = Agents::Tasks.refusal(review, thread, access.write?(repository)))
        Session.session.flash["error"] = refusal
      elsif instruct && (again = Agents::Tasks.repeat(review, create_request.body))
        Session.session.flash["error"] = Agents::Tasks.repeated(review, again)
      else
        begin
          Threads::Open.new.reply(review, thread, Reviews::Author.user(user), create_request.body, instruct)
          Session.session.flash["notice"] = "Sent to #{review.author_name}. #{Agents::Tasks.waiting(review)}" if instruct
        rescue ex : Threads::Refused
          Session.session.flash["error"] = ex.message || "The reply was not saved."
        end
      end
      redirect to: thread_path(organization, review, thread), status: 303
    end
  end
end
