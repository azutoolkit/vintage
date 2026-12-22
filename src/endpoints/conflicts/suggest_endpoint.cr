module Vintage
  # Has a model propose how to resolve the conflicts. The person's own choices so far are kept first.
  struct Conflicts::SuggestEndpoint
    include Azu::Endpoint(Conflicts::AnswerRequest, Azu::Response::Empty)
    include Tenancy
    include ConflictAnswers

    post "/:org/reviews/:number/conflicts/suggest"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      reading = Conflicts::Reading.new(review, repository, Repositories::Visibility.for(organization, user))
      if refusal = Conflicts::Commit.refusal(review, repository, reading, access.write?(repository))
        Session.session.flash["error"] = refusal
      elsif !Conflicts::Suggest.offered?(organization, repository)
        Session.session.flash["error"] = "The model check is off for #{repository.full_name}. An owner can switch it on."
      else
        Conflicts::Draft.save(review, user, reading, chosen(review, user, reading))
        Conflicts::Suggest.request(review, reading)
      end
      redirect to: "/#{organization.slug}/reviews/#{review.number}/conflicts#outcome", status: 303
    end

    # What the form gave, without what a rule had filled in: that is decided only by a preview, which shows it.
    private def chosen(review : Review, user : User, reading : Conflicts::Reading) : Hash(String, {String, String})
      kept = Conflicts::Draft.answers(Conflicts::Draft.find(review, user), reading)
      regions = reading.regions
      given(review, reading).reject do |key, (choice, _)|
        path, region = regions[key]? || next true
        !kept.has_key?(key) && Conflicts::Rules.for(path, region, review.base_ref).try(&.choice) == choice
      end
    end
  end
end
