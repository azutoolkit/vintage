module Vintage
  # The review workspace: what the change is for, then its diff. `?rev=2` picks a revision, `?from=1&rev=2`
  # shows only what changed between two of them, `?file=<id>` one file with all of its lines, `?view=split` old
  # beside new (remembered), `?blame=<id>` who last changed one file's lines, `?tab=diff` which part is in front.
  struct Reviews::ShowEndpoint
    include Azu::Endpoint(Reviews::ShowRequest, Reviews::ShowPage)
    include Tenancy

    get "/:org/reviews/:number"

    def call : Reviews::ShowPage
      user = viewer!
      organization = organization!
      access = access(organization, user)
      review, repository = review!(organization, access)
      # Opening a review is reading what was said about it.
      Notify.read(organization, user.github_id, review)

      revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
      selected = pick(revisions, show_request.rev)
      from = show_request.from.to_i?.try { |number| revisions.find { |revision| revision.number == number } }
      from = nil unless from && selected && from.ready? && selected.ready? && from.number < selected.number

      visibility = Repositories::Visibility.for(organization, user)
      view = Reviews::Workspace.new(review, repository, revisions, selected, from, show_request.file.to_i64?, visibility)
      verdict = Reviews::Verdict.new(organization, review, repository, revisions, user, access.write?(repository), visibility)
      board = Threads::Board.new(review, view, user, access.write?(repository), organization_admin?(organization))
      # A page that refreshes itself in the background must not use up a message meant for the next page.
      messages = show_request.live.empty? ? flash_messages : {} of String => String
      landing = Landing::Panel.new(organization, review, repository, access.write?(repository))
      agents = Agents::ReviewPanel.new(organization, review, revisions, access.write?(repository))
      reading = Reviews::Reading.for(user, organization, view, show_request.view, show_request.blame)
      Reviews::ShowPage.new(shell(user, organization, "inbox", access), organization, view, verdict, board, landing, messages, agents, reading,
        show_request.place, Reviews::Since.for(review, revisions, user), Reviews::Timeline.of(review, repository, revisions, view.visibility))
    end

    # The revision asked for; otherwise the latest one whose diff has been read, else the latest.
    private def pick(revisions : Array(Revision), asked : String) : Revision?
      asked.to_i?.try { |number| revisions.find { |revision| revision.number == number } } ||
        revisions.reverse.find(&.ready?) || revisions.last?
    end
  end
end
