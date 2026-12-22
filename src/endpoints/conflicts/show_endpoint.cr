module Vintage
  # What stands between a review and its target branch: each conflict with both sides and where the target
  # branch's side came from.
  struct Conflicts::ShowEndpoint
    include Azu::Endpoint(Conflicts::ShowRequest, Conflicts::ShowPage)
    include Tenancy

    get "/:org/reviews/:number/conflicts"

    def call : Conflicts::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      visibility = Repositories::Visibility.for(organization, user)
      reading = Conflicts::Reading.new(review, repository, visibility)
      refusal = Conflicts::Commit.refusal(review, repository, reading, access.write?(repository))
      answers = refusal ? {} of String => Conflicts::Answer : Conflicts::Draft.answers(Conflicts::Draft.find(review, user), reading)
      # Whoever could approve this review learns that writing lines of it takes that away.
      approves = review.author_user_id != user.id && !Reviews::Approve.alone?(review, user)
      suggestion = Conflicts::Suggest.of(review, reading) unless refusal
      offered = refusal.nil? && Conflicts::Suggest.offered?(organization, repository)
      # A page that refreshes itself in the background must not use up a message meant for the next page.
      messages = show_request.live.empty? ? flash_messages : {} of String => String
      Conflicts::ShowPage.new(shell(user, organization, "inbox", access), organization, review, repository, reading, visibility,
        refusal, Conflicts::Resolution.new(repository, reading, answers), approves, messages, suggestion, offered)
    end
  end
end
