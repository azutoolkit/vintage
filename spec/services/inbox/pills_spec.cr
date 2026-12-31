require "../../spec_helper"

private record Tray, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop, agent : Agent, review : Review

# ana's agent opens a change; ben can approve it. Landing is on.
private def tray(landing : Bool = true) : Tray
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: false)
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = landing
  repository.save!
  workshop = Fixtures.seeded(repository)
  agent, _token = Fixtures.agent(organization, ana)
  workshop.commit("work", "Greet", {"src/greeting.rb" => "puts :hello\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Vintage::Reviews::Author.new(Review::AGENT, agent.name, nil, agent.id), "Greet people", "work").review
  Tray.new(organization, ana, ben, repository, workshop, agent, review)
end

private def sorted(tray : Tray, user : User) : Vintage::Inbox::Views::Sorted
  access = Vintage::Repositories::Access.for(tray.organization, user)
  rows = Vintage::Reviews::Listing.new(tray.organization, access).open
  standing = Vintage::Reviews::Standing.for(tray.organization, rows.compact_map(&.target))
  Vintage::Inbox::Views::Sorted.new(rows, standing, user, access, tray.organization)
end

private def pill(tray : Tray, user : User = tray.ben) : Vintage::Inbox::Pills::Pill
  sorted(tray, user).pills[tray.review.id.not_nil!]
end

private def entry(tray : Tray, state : String, failure : String? = nil) : LandingEntry
  target = Vintage::Landing::Queue.target(tray.review).not_nil!
  entry = LandingEntry.new(tray.organization.id.not_nil!, tray.repository.id.not_nil!, tray.review.id.not_nil!, target.id.not_nil!, "ben")
  entry.state = state
  entry.failure = failure
  entry.save!
  entry
end

private def task(tray : Tray, state : String, kind : String = AgentTask::INSTRUCTION) : AgentTask
  task = AgentTask.new(tray.organization.id.not_nil!, tray.review.id.not_nil!, tray.agent.id.not_nil!, "Do it")
  task.state = state
  task.kind = kind
  task.save!
  task
end

private def approve(tray : Tray) : Nil
  Vintage::Reviews::Approve.give(tray.review, Vintage::Landing::Queue.target(tray.review).not_nil!, tray.ben)
end

describe Vintage::Inbox::Pills do
  it "says whose approval is missing, and to the viewer who can give it that it is theirs" do
    tray = tray()
    pill(tray).words.should eq "Needs your approval"
    approve(tray)
    pill(tray).words.should eq "Ready to land"
    pill(tray).detail.should eq "Approved, ready to land"
  end

  it "says approved, not ready to land, where Vintage does not land" do
    tray = tray(landing: false)
    approve(tray)
    pill(tray).words.should eq "Approved"
    sorted(tray, tray.ben).of("ready").should be_empty
  end

  it "says the first thing that applies: what stopped it, landing, the agent, then approvals" do
    tray = tray()
    working = task(tray, AgentTask::QUEUED)
    pill(tray).words.should eq "Waiting for agent"
    working.state = AgentTask::CLAIMED
    working.save!
    pill(tray).words.should eq "Agent working"

    line = entry(tray, LandingEntry::TESTING)
    pill(tray).words.should eq "Landing"

    line.state = LandingEntry::FAILED
    line.failure = Vintage::Landing::Failure.checks_failed(["ci"], [] of String, "0123456789")
    line.save!
    pill(tray).words.should eq "Did not land"
    pill(tray).detail.should eq "Did not land: checks failed"
    line.state = LandingEntry::CONFLICT
    line.save!
    pill(tray).words.should eq "Conflict"
  end

  it "does not blame a new revision for how the one before landed" do
    tray = tray()
    entry(tray, LandingEntry::FAILED, "Something broke.")
    tray.workshop.commit("work", "Greet again", {"src/greeting.rb" => "puts :hi\n"})
    Vintage::Agents::Operations.new(tray.agent).submit("acme/platform", "work", review: tray.review.number)
    pill(tray).words.should eq "Needs your approval"
  end

  it "does not count another agent's review as work on the change" do
    tray = tray()
    task(tray, AgentTask::CLAIMED, AgentTask::REVIEW)
    pill(tray).words.should eq "Needs your approval"
  end

  it "says a change the branch already has is there, and does not call it blocked" do
    tray = tray()
    entry(tray, LandingEntry::FAILED, Vintage::Landing::Failure.already_there("main"))
    pill(tray).words.should eq "Already on main"
    sorted(tray, tray.ben).of("blocked").should be_empty
  end
end

describe Vintage::Inbox::Views do
  it "sorts the open reviews into views that agree with the pills, and counts them on the page" do
    tray = tray()
    entry(tray, LandingEntry::FAILED, "Something broke.")
    tray.workshop.commit("two", "Two", {"src/two.rb" => "puts 2\n"}, from: "main")
    Vintage::Reviews::Submit.new.open(tray.repository, Fixtures.author(tray.ana), "Add two", "two")

    views = sorted(tray, tray.ben)
    {"needs" => 2, "blocked" => 1, "ready" => 0, "working" => 0, "mine" => 0, "" => 2}.each do |view, count|
      views.of(view).size.should eq count
    end
    body = Web.get(Web.signed_in_as(tray.ben), "/acme/inbox?show=blocked").body
    body.should contain "Greet people"
    body.should_not contain "Add two"
    body.should match(/href="\/acme\/inbox\?show=blocked" aria-current="page"[^>]*>Blocked <span class="count">1<\/span>/)
    body.should contain %(>All <span class="count">2</span>)
    Web.get(Web.signed_in_as(tray.ben), "/acme/inbox?show=ready").body.should contain "Nothing is ready to land"
  end
end
