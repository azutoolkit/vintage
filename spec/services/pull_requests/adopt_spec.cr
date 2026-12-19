require "../../spec_helper"

private record Yard, organization : Organization, ana : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def github : FakeGitHub
  Vintage::GitHub.api.as(FakeGitHub)
end

private def yard(mirror : Bool = true) : Yard
  Vintage::Hosts.current = TokenHost.new(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin")))
  Fixtures.app
  ana = Fixtures.user("ana")
  organization = Fixtures.organization("acme", members: [ana], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.pull_requests = mirror
  repository.landing_enabled = true
  repository.save!
  workshop = Vintage::Hosts::Workshop.for(Vintage::Hosts::Local.new(File.join(SCRATCH, "origin")), repository)
  workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => "line 1\nline 2\n"})
  Yard.new(organization, ana, repository, workshop)
end

private def adopt : Vintage::PullRequests::Adopt
  Vintage::PullRequests::Adopt.new(github, Vintage::Hosts.current)
end

# A branch with one commit and a pull request for it, as someone would open on GitHub.
private def pull(yard : Yard, branch : String = "fix", title : String = "Fix the thing", **options) : Vintage::GitHub::PullRequest
  tip = yard.workshop.commit(branch, title, {"src/#{branch}.rb" => "1\n"}, from: "main")
  github.open_pull("acme/platform", title, branch, tip, **options)
end

describe Vintage::PullRequests::Adopt do
  it "opens a review for a pull request opened on GitHub" do
    yard = yard()
    pull = pull(yard, body: "It was broken.", author: "ana")

    adopt.event(yard.repository, "opened", pull, "ana").should be_true

    review = Review.find_by!(pull_number: 1)
    review.origin.should eq Review::GITHUB
    review.title.should eq "Fix the thing"
    review.intent.should eq "It was broken."
    review.source_ref.should eq "fix"
    review.base_ref.should eq "main"
    review.author_user_id.should eq yard.ana.id
    review.pull_state.should eq "open"
    Revision.where(review_id: review.id.not_nil!).count.should eq 1
    github.pulls["acme/platform"].size.should eq 1
    github.pulls["acme/platform"].first.body.should contain "V-1 in Vintage"
    github.statuses.last[3].should eq "vintage/review"
  end

  it "keeps the name of an author who never signed in to Vintage" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard, author: "stranger"), "stranger")

    review = Review.find_by!(pull_number: 1)
    review.author_user_id.should be_nil
    review.author_name.should contain "stranger"
  end

  it "adopts a pull request once, however often GitHub says it was opened" do
    yard = yard()
    pull = pull(yard)

    adopt.event(yard.repository, "opened", pull, "ana").should be_true
    adopt.event(yard.repository, "opened", pull, "ana").should be_false
    adopt.catch_up(yard.repository).should eq 0

    Review.count.should eq 1
  end

  it "waits for a draft to be ready" do
    yard = yard()
    draft = pull(yard, draft: true)

    adopt.event(yard.repository, "opened", draft, "ana").should be_false
    Review.count.should eq 0

    ready = github.change_pull("acme/platform", 1, &.copy_with(draft: false))
    adopt.event(yard.repository, "ready_for_review", ready, "ana").should be_true
    Review.count.should eq 1
  end

  it "leaves a pull request from a fork, one the app opened, and one from a branch Vintage pushed" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard, "a", head_repository: "stranger/platform"), "stranger").should be_false
    adopt.event(yard.repository, "opened", pull(yard, "b", author: "vintage-for-acme[bot]"), "vintage-for-acme[bot]").should be_false
    adopt.event(yard.repository, "opened", pull(yard, "vintage/review/9"), "ana").should be_false

    Review.count.should eq 0
  end

  it "does nothing while the repository's switch is off" do
    yard = yard(mirror: false)
    adopt.event(yard.repository, "opened", pull(yard), "ana").should be_false
    adopt.catch_up(yard.repository).should eq 0
    Review.count.should eq 0
    github.calls.should be_empty
  end

  it "links the pull request someone opened for a branch a review already follows" do
    yard = yard()
    yard.repository.pull_requests = false
    yard.repository.save!
    tip = yard.workshop.commit("fix", "Fix", {"src/fix.rb" => "1\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Fix the thing", "fix").review
    yard.repository.pull_requests = true
    yard.repository.save!

    adopt.event(yard.repository, "opened", github.open_pull("acme/platform", "By hand", "fix", tip), "ana").should be_true

    Review.count.should eq 1
    Review.find!(review.id.not_nil!).pull_number.should eq 1
    Review.find!(review.id.not_nil!).origin.should eq Review::VINTAGE
  end

  it "adds a revision for a new commit, once" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard), "ana")
    review = Review.find_by!(pull_number: 1)
    tip = yard.workshop.commit("fix", "More", {"src/fix.rb" => "2\n"})
    pushed = github.change_pull("acme/platform", 1, &.copy_with(head_sha: tip))

    adopt.event(yard.repository, "synchronize", pushed, "ana").should be_true
    adopt.event(yard.repository, "synchronize", pushed, "ana").should be_false

    revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    revisions.size.should eq 2
    revisions.last.head_sha.should eq tip
  end

  it "takes a new title from GitHub for a review that started there" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard), "ana")
    renamed = github.change_pull("acme/platform", 1, &.copy_with(title: "Fix the other thing"))

    adopt.event(yard.repository, "edited", renamed, "ana").should be_true
    Review.find_by!(pull_number: 1).title.should eq "Fix the other thing"
    adopt.event(yard.repository, "edited", renamed, "ana").should be_false
  end

  it "closes the review when the pull request is closed, and opens it again with it" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard), "ana")
    closed = github.change_pull("acme/platform", 1, &.copy_with(state: "closed"))

    adopt.event(yard.repository, "closed", closed, "ben").should be_true
    review = Review.find_by!(pull_number: 1)
    review.status.should eq Review::CLOSED
    review.closed_by.should eq "ben"
    review.pull_state.should eq "closed"
    github.comments.should be_empty

    reopened = github.change_pull("acme/platform", 1, &.copy_with(state: "open"))
    adopt.event(yard.repository, "reopened", reopened, "ben").should be_true
    Review.find_by!(pull_number: 1).status.should eq Review::OPEN
    Review.find_by!(pull_number: 1).closed_by.should be_nil
  end

  it "marks the review landed outside Vintage when the pull request is merged on GitHub, and takes it out of the queue" do
    yard = yard()
    adopt.event(yard.repository, "opened", pull(yard), "ana")
    review = Review.find_by!(pull_number: 1)
    Vintage::Landing::Queue.request(yard.organization, review, yard.repository, "ana")
    merged = github.change_pull("acme/platform", 1, &.copy_with(state: "closed", merged: true))

    adopt.event(yard.repository, "closed", merged, "ben").should be_true

    after = Review.find_by!(pull_number: 1)
    after.status.should eq Review::LANDED
    after.land_requested_at.should be_nil
    github.pulls["acme/platform"].first.body.should contain "Merged on GitHub."
    github.comments.should be_empty
  end

  it "catches up on what no webhook told: a new pull request, a new commit and a closed one" do
    yard = yard()
    pull(yard, "one", "One")
    pull(yard, "two", "Two")
    adopt.catch_up(yard.repository).should eq 2
    Review.count.should eq 2

    tip = yard.workshop.commit("one", "More", {"src/one.rb" => "2\n"})
    github.change_pull("acme/platform", 1, &.copy_with(head_sha: tip))
    github.change_pull("acme/platform", 2, &.copy_with(state: "closed"))
    pull(yard, "three", "Three")

    adopt.catch_up(yard.repository).should eq 3
    Review.count.should eq 3
    Revision.where(review_id: Review.find_by!(pull_number: 1).id.not_nil!).count.should eq 2
    Review.find_by!(pull_number: 2).status.should eq Review::CLOSED
  end
end
