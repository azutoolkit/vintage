require "../spec_helper"

private record Scene, organization : Organization, ana : User, ben : User, cat : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop, agent : Agent

# acme/platform with landing on: ana opens "Greet people", and cat's agent opens "Change the app".
private def scene : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: true)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  cat = Fixtures.user("cat")
  organization = Fixtures.organization("acme", members: [ana, ben, cat], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  workshop = Fixtures.seeded(repository)
  agent, _token = Fixtures.agent(organization, cat)
  workshop.commit("greeting", "Greet people", {"src/greeting.rb" => "puts :hello\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Greet people", "greeting")
  workshop.commit("work", "Change the app", {"src/work.rb" => "puts :work\n"}, from: "main")
  Vintage::Agents::Operations.new(agent).submit("acme/platform", "work", "Change the app")
  Scene.new(organization, ana, ben, cat, repository, workshop, agent)
end

describe "the inbox views" do
  it "shows what the viewer can approve, their own and their agents' reviews, or everything" do
    scene = scene()
    ben = Web.signed_in_as(scene.ben)
    everything = Web.get(ben, "/acme/inbox").body
    everything.should contain "Greet people"
    everything.should contain "Change the app"
    everything.should contain "2 reviews, riskiest first."
    everything.should contain %(href="/acme/inbox?show=needs")
    Web.get(ben, "/acme/inbox?show=nonsense").body.should contain "Change the app"

    needs = Web.get(ben, "/acme/inbox?show=needs").body
    needs.should contain "Greet people"
    needs.should contain "Change the app"

    ana = Web.signed_in_as(scene.ana)
    hers = Web.get(ana, "/acme/inbox?show=needs").body
    hers.should_not contain "Greet people"
    hers.should contain "Change the app"
    mine = Web.get(ana, "/acme/inbox?show=mine").body
    mine.should contain "Greet people"
    mine.should_not contain "Change the app"

    cat = Web.signed_in_as(scene.cat)
    supervised = Web.get(cat, "/acme/inbox?show=mine").body
    supervised.should contain "Change the app"
    supervised.should_not contain "Greet people"

    review = Review.find_by!(number: 1)
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ben)
    after = Web.get(Web.signed_in_as(scene.ben), "/acme/inbox?show=needs").body
    after.should_not contain "Greet people"
    after.should contain "Change the app"
  end
end

describe "the review page header" do
  it "offers Approve to someone who may approve and says who supervises an agent" do
    scene = scene()
    ben = Web.signed_in_as(scene.ben)
    page = Web.get(ben, "/acme/reviews/2").body
    page.should contain %(<div class="review-actions">)
    # One place to approve, beside what the revision needs (and the bar that stands in for it on the diff and on a
    # phone): the header keeps the revisions and the agent.
    page.scan(%(action="/acme/reviews/2/approvals")).size.should eq 2
    header = page[page.index!(%(<div class="review-actions">))...page.index!("</header>")]
    header.should_not contain "Approve"
    page.should contain "agent, supervised by @cat"
    page.should contain "Instruct agent"

    own = Web.get(Web.signed_in_as(scene.ana), "/acme/reviews/1").body
    own.should_not contain %(action="/acme/reviews/1/approvals")
    own.should_not contain "supervised by"
  end
end

describe "the landing page for every repository" do
  it "lists approved reviews nobody has asked to land" do
    scene = scene()
    ben = Web.signed_in_as(scene.ben)
    Web.get(ben, "/acme/landing").body.should_not contain "Waiting on a person"
    review = Review.find_by!(number: 1)
    Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, scene.ben)
    waiting = Web.get(ben, "/acme/landing").body
    waiting.should contain "Waiting on a person"
    waiting.should contain "Greet people"
    waiting.should_not contain "Change the app"
  end
end
