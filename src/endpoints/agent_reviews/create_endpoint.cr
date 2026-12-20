module Vintage
  # Asks an agent to review the review. Needs write access to the repository, as approving does.
  struct AgentReviews::CreateEndpoint
    include Azu::Endpoint(AgentReviews::CreateRequest, Azu::Response::Empty)
    include Tenancy

    post "/:org/reviews/:number/agent_reviews"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      back = "/#{organization.slug}/reviews/#{review.number}"
      unless access.write?(repository)
        Session.session.flash["error"] = "Asking an agent to review needs write access to #{repository.full_name} on GitHub."
        return redirect to: back, status: 303
      end
      name = create_request.agent.strip.downcase
      reviewer = Agent.find_by(organization_id: organization.id.not_nil!, name: name)
      begin
        raise Agents::Refused.new("There is no agent named #{name} in #{organization.login}.") unless reviewer
        Agents::Reviewers.request(review, reviewer, user.handle.lchop('@'))
        Session.session.flash["notice"] = "Asked #{reviewer.name} to review #{review.label}."
      rescue ex : Agents::Refused
        Session.session.flash["error"] = ex.message || "That agent cannot review this."
      end
      redirect to: back, status: 303
    end
  end
end
