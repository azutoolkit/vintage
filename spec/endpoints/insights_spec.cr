require "../spec_helper"
require "../support/web"

private record Scene, organization : Organization, ana : User, ben : User

# ana opened V-1 in platform and ben approved it; docs has nothing yet.
private def scene : Scene
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform", "docs"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("greeting", "Greet people", {"src/greeting.rb" => "puts :hello\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Greet people", "greeting").review
  Vintage::Reviews::Approve.give(review, Vintage::Landing::Queue.target(review).not_nil!, ben)
  Scene.new(organization, ana, ben)
end

# One check on each of these commits of main, six minutes long, a minute ago.
private def ran(scene : Scene, repository : String, commits : Hash(String, String), name : String = "test") : Nil
  commits.each_with_index do |(letter, conclusion), index|
    at = Time.utc - 8.minutes + index.seconds
    run = Vintage::GitHub::FinishedRun.new(index + 1_i64, 1_i64, name, conclusion, at, at + 6.minutes)
    Vintage::Insights::CheckRuns.keep(Fixtures.repository(scene.organization, repository), letter * 40, "main", run)
  end
end

describe "the Insights page" do
  it "shows each repository's flow and who was waited on, over 30 days by default" do
    scene = scene()
    response = Web.get(Web.signed_in_as(scene.ana), "/acme/insights")

    response.status_code.should eq 200
    body = response.body
    body.should contain %(href="/acme/insights?repo=platform")
    body.should contain %(href="/acme/insights?repo=docs")
    body.should contain %(<a href="/acme/insights" aria-current="page">30 days</a>)
    body.should contain "under a minute"
    body.should contain "Anyone with write access"
    body.should contain "Nothing finished landing in this period."
    body.should contain %(data-key="g n")
  end

  it "narrows to one repository and keeps the period" do
    scene = scene()
    body = Web.get(Web.signed_in_as(scene.ana), "/acme/insights?days=7&repo=platform").body

    body.should contain %(aria-current="page">7 days</a>)
    body.should contain %(href="/acme/insights?days=7&amp;repo=platform")
    body.should_not contain %(repo=docs)
    body.should contain %(href="/acme/insights?days=7">All repositories</a>)
  end

  it "reads a period it does not offer as 30 days" do
    scene = scene()
    Web.get(Web.signed_in_as(scene.ana), "/acme/insights?days=365").body.should contain %(aria-current="page">30 days</a>)
  end

  it "leaves out a repository the viewer cannot read, and answers 404 when it is asked for" do
    scene = scene()
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ben"])
    ben = Web.signed_in_as(scene.ben)

    Web.get(ben, "/acme/insights").body.should_not contain "repo=platform"
    Web.get(ben, "/acme/insights?repo=platform").status_code.should eq 404
    Web.get(ben, "/acme/insights?repo=nothing").status_code.should eq 404
  end

  it "says that CI finished nothing, when it did not" do
    scene = scene()
    body = Web.get(Web.signed_in_as(scene.ana), "/acme/insights").body

    body.should contain "CI finished nothing in this period."
    body.should_not contain "<svg height"
  end

  it "draws how CI did, and says it in a table and in words too" do
    scene = scene()
    ran(scene, "platform", {"b" => "success", "c" => "success", "a" => "failure"})
    body = Web.get(Web.signed_in_as(scene.ana), "/acme/insights?days=7").body

    body.should contain %(<dd class="ci-value">67%</dd>)
    body.should contain "2 of 3 passed the first time"
    body.should contain "platform has been failing for"
    body.scan(%(class="ci-failed")).size.should eq 1
    body.should contain "2 passed, 1 failed</text>"
    body.should contain %(<td>2</td><td>1</td><td>6 min</td>)
    body.should contain %(1 of 3 <span class="muted">(33%)</span>)
    body.should contain "Results per day"
    body.should_not match /<(line|rect|circle|text)[^>]* \w+=""/ # every mark has a place
    body.should_not contain "days before</dd>"                   # nothing to compare with
    Web.get(Web.signed_in_as(scene.ana), "/acme/insights?days=90").body.should contain "Results per week"
  end

  it "leaves out the CI of a repository the viewer cannot read" do
    scene = scene()
    ran(scene, "platform", {"a" => "failure"})
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["ben"])

    Web.get(Web.signed_in_as(scene.ben), "/acme/insights").body.should contain "CI finished nothing in this period."
  end

  it "shows a check's name as text" do
    scene = scene()
    ran(scene, "platform", {"a" => "failure"}, name: "<b>test</b>")
    body = Web.get(Web.signed_in_as(scene.ana), "/acme/insights").body

    body.should contain "&lt;b&gt;test"
    body.should_not contain "<b>test"
  end

  it "answers 404 to someone outside the organization" do
    scene()
    eve = Fixtures.user("eve")
    Fixtures.organization("globex", members: [eve])

    Web.get(Web.signed_in_as(eve), "/acme/insights").status_code.should eq 404
  end
end
