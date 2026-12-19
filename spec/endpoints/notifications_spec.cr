require "../spec_helper"
require "../support/web"

private record Scene, organization : Organization, ana : User, ben : User, review : Review

# ana opened V-1; ben commented on it and approved it.
private def scene : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("greeting", "Greet people", {"src/greeting.rb" => "puts :hello\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Greet people", "greeting").review
  revision = Vintage::Landing::Queue.target(review).not_nil!
  Vintage::Threads::Open.new.call(review, revision, Fixtures.author(ben), "Why <b>hello</b>?")
  Vintage::Reviews::Approve.give(review, revision, ben)
  Scene.new(organization, ana, ben, review)
end

describe "the For you page" do
  it "lists what a person was told, newest first, and counts it in the header" do
    scene = scene()
    body = Web.get(Web.signed_in_as(scene.ana), "/acme/for-you").body

    body.should contain "V-1 has its approvals: Greet people."
    body.should contain "ben commented on V-1: Greet people."
    body.index("has its approvals").not_nil!.should be < body.index("ben commented").not_nil!
    body.should contain %(href="/acme/reviews/1")
    body.should contain %(<span class="count new">2<span class="sr-only"> unread</span></span>)
    body.should contain "Mark all as read"
  end

  it "shows a person only what they were told" do
    scene = scene()
    body = Web.get(Web.signed_in_as(scene.ben), "/acme/for-you").body

    body.should contain "Nothing for you yet"
    body.should_not contain "has its approvals"
    body.should_not contain %(class="count new")
  end

  it "marks everything read on request and answers 303" do
    scene = scene()
    ana = Web.signed_in_as(scene.ana)
    response = Web.post(ana, "/acme/for-you/read")

    response.status_code.should eq 303
    response.location.should eq "/acme/for-you"
    body = Web.get(ana, "/acme/for-you").body
    body.should contain "V-1 has its approvals"
    body.should_not contain "Mark all as read"
    body.should_not contain %(class="count new")
  end

  it "marks what was said about a review as read when the review is opened" do
    scene = scene()
    ana = Web.signed_in_as(scene.ana)
    Web.get(ana, "/acme/reviews/1").body.should_not contain %(class="count new")
    Vintage::Notify.unread(scene.organization, scene.ana.github_id).should eq 0
  end

  it "is closed to people outside the organization" do
    scene()
    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve])
    client = Web.signed_in_as(eve)
    Web.get(client, "/acme/for-you").status_code.should eq 404
    Web.post(client, "/acme/for-you/read").status_code.should eq 404
  end
end
