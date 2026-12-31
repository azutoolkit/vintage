module Vintage
  # Takes back the instructions the review's agent has not answered yet.
  struct AgentTasks::RecallEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/instructions/recall"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      if access.write?(repository)
        count = Agents::Tasks.recall(review, user.handle.lchop('@'))
        Session.session.flash["notice"] = case count
                                          when 0 then "#{review.author_name} has nothing left to take back."
                                          when 1 then "Took back 1 instruction. #{review.author_name} is not asked for it any more."
                                          else        "Took back #{count} instructions. #{review.author_name} is not asked for them any more."
                                          end
      else
        Session.session.flash["error"] = "Taking work back from #{review.author_name} needs write access to #{repository.full_name} on GitHub."
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}?tab=activity", status: 303
    end
  end
end
