module Vintage
  # Takes a review back from the agent that has not finished it.
  struct AgentReviews::CancelEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/agent_reviews/:task/cancel"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      back = "/#{organization.slug}/reviews/#{review.number}"
      task = params["task"].to_s.to_i64?.try { |id| AgentTask.find?(id) }
      if !access.write?(repository)
        Session.session.flash["error"] = "Withdrawing an agent's review needs write access to #{repository.full_name} on GitHub."
      elsif task.nil?
        Session.session.flash["error"] = "That review is no longer there."
      else
        begin
          Agents::Reviewers.cancel(review, task, user.handle.lchop('@'))
          Session.session.flash["notice"] = "Withdrawn."
        rescue ex : Agents::Refused
          Session.session.flash["error"] = ex.message || "It cannot be withdrawn."
        end
      end
      redirect to: back, status: 303
    end
  end
end
