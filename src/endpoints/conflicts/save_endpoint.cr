module Vintage
  # Keeps what a person has decided about the conflicts so far; the page then shows what it makes of the files.
  struct Conflicts::SaveEndpoint
    include Azu::Endpoint(Conflicts::AnswerRequest, Azu::Response::Empty)
    include Tenancy
    include ConflictAnswers

    post "/:org/reviews/:number/conflicts"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      reading = Conflicts::Reading.new(review, repository, Repositories::Visibility.for(organization, user))
      if refusal = Conflicts::Commit.refusal(review, repository, reading, access.write?(repository))
        Session.session.flash["error"] = refusal
      else
        Conflicts::Draft.save(review, user, reading, given(review, reading))
        unless reading.head == answer_request.head && reading.target == answer_request.target
          Session.session.flash["error"] = "The review or #{review.base_ref} moved while you were deciding. Your answers are kept where the lines are still the same."
        end
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}/conflicts#outcome", status: 303
    end
  end
end
