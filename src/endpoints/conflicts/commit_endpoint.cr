module Vintage
  # Commits a resolution to the review's branch. What the form says has to be what the person saw in the preview:
  # an answer changed since then is kept and shown first.
  struct Conflicts::CommitEndpoint
    include Azu::Endpoint(Conflicts::AnswerRequest, Azu::Response::Empty)
    include Tenancy
    include ConflictAnswers

    post "/:org/reviews/:number/conflicts/commit"

    def call : Azu::Response::Empty
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      base = "/#{organization.slug}/reviews/#{review.number}"
      visibility = Repositories::Visibility.for(organization, user)
      can_write = access.write?(repository)

      reading = Conflicts::Reading.new(review, repository, visibility)
      if refusal = Conflicts::Commit.refusal(review, repository, reading, can_write)
        return back(base, refusal)
      elsif Conflicts::Draft.save(review, user, reading, given(review, reading))
        return back(base, "You changed an answer since the preview. Look at it again, then commit.")
      end
      Conflicts::Commit.new(organization, repository, review, user, visibility)
        .run(answer_request.head, answer_request.target, can_write)
      Session.session.flash["notice"] = "The conflicts are resolved on #{review.source_ref}. The new revision needs its approvals."
      redirect to: base, status: 303
    rescue ex : Conflicts::Commit::Refused
      back(base, ex.message || "Nothing was committed.")
    rescue ex : Git::Error | GitHub::Error
      Log.warn { "conflicts: #{base} could not be committed (#{ex.is_a?(Git::Error) ? ex.logged : ex.message})" }
      back(base, "Git could not commit the resolution. Your answers are kept; try again in a moment.")
    end

    private def back(base : String?, why : String) : Azu::Response::Empty
      Session.session.flash["error"] = why
      redirect to: base ? "#{base}/conflicts#outcome" : "/", status: 303
    end
  end
end
