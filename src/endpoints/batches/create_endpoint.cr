module Vintage
  # Sends the comments a person collected on a review, together.
  struct Batches::CreateEndpoint
    include Azu::Endpoint(Batches::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/batch"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      back = "/#{organization.slug}/reviews/#{review.number}"
      back += "?rev=#{create_request.revision.to_i}" if create_request.revision.to_i?
      to_agent = create_request.action == "agent"

      if create_request.action == "discard"
        count = Threads::Drafts.discard_all(review, user)
        Session.session.flash["notice"] = "Discarded #{count == 1 ? "1 pending comment" : "#{count} pending comments"}."
      elsif to_agent && (refusal = Agents::Tasks.refusal(review, nil, access.write?(repository)))
        Session.session.flash["error"] = refusal
      else
        begin
          sent = Threads::Batch.new.send(review, user, create_request.summary, to_agent)
          count = sent.threads.size == 1 ? "1 comment" : "#{sent.threads.size} comments"
          Session.session.flash["notice"] = to_agent ? "Sent #{count} to #{review.author_name}. #{Agents::Tasks.waiting(review)}" : "Posted #{count}."
          back = "#{back.split('?').first}#batch-#{sent.batch.id}"
        rescue ex : Threads::Refused
          Session.session.flash["error"] = ex.message || "The comments were not sent."
        end
      end
      redirect to: back, status: 303
    end
  end
end
