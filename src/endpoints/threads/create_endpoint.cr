module Vintage
  # Starts a thread on a line of the diff, or on the change as a whole. Anyone who can read the review can.
  struct Threads::CreateEndpoint
    include Azu::Endpoint(Threads::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/threads"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      back = "/#{organization.slug}/reviews/#{review.number}"
      revision = Revision.find_by(review_id: review.id.not_nil!, number: create_request.revision.to_i? || 0)
      instruct = create_request.mode == "instruct"

      if revision.nil?
        Session.session.flash["error"] = "That revision is not part of #{review.label}."
      elsif !Repositories::Visibility.for(organization, user).on(review).visible?(repository, create_request.path.presence)
        # Answered like a path that is not in the diff: a thread quotes the line it is on.
        Session.session.flash["error"] = "#{create_request.path} is not a file of #{revision.label}."
      elsif instruct && (refusal = Agents::Tasks.refusal(review, nil, access.write?(repository)))
        Session.session.flash["error"] = refusal
      else
        begin
          thread = Threads::Open.new.call(review, revision, Reviews::Author.user(user), create_request.body,
            create_request.path.presence, create_request.side, create_request.line.to_i?, instruct)
          back = "#{back}?rev=#{revision.number}#thread-#{thread.id}"
        rescue ex : Threads::Refused
          Session.session.flash["error"] = ex.message || "The comment was not saved."
          back = "#{back}?rev=#{revision.number}"
        end
      end
      redirect to: back, status: 303
    end
  end
end
