require "../../spec_helper"

private POLICY = <<-YAML
  rules:
    - name: app-code
      when:
        paths: ["src/**"]
      require:
        team: owners
  YAML

private record Town, organization : Organization, ana : User, ben : User, cho : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

# ana writes, ben and cho review. `owners` is the team the policy asks for changes under src/.
private def town(ci : Bool = true, policy : String? = nil, owners : Array(String) = [] of String) : Town
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"), ci: ci)
  ana, ben, cho = Fixtures.user("ana"), Fixtures.user("ben"), Fixtures.user("cho")
  organization = Fixtures.organization("acme", members: [ana, ben, cho], repositories: ["platform"])
  Organization.where(id: organization.id.not_nil!).update_all(policy: policy) if policy
  organization = Organization.find!(organization.id.not_nil!)
  unless owners.empty?
    team = Team.new(organization.id.not_nil!, Fixtures.github_id, "owners", "owners")
    team.save!
    [ana, ben, cho].select { |user| owners.includes?(user.login) }.each do |user|
      TeamMember.new(team.id.not_nil!, user.github_id.not_nil!, user.login.not_nil!).save!
    end
  end
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  Town.new(organization, ana, ben, cho, repository, Fixtures.seeded(repository))
end

private def app(text : String) : String
  (1..12).map { |n| n == 6 ? text : "line #{n}" }.join("\n") + "\n"
end

private def change(town : Town, branch : String = "six", text : String = "line six", title : String = "Spell out six") : Review
  town.workshop.commit(branch, title, {"src/app.rb" => app(text)}, from: "main")
  Vintage::Reviews::Submit.new.open(town.repository, Fixtures.author(town.ana), title, branch).review
end

private def revision(review : Review) : Revision
  Vintage::Landing::Queue.target(review).not_nil!
end

private def told(user : User, kind : String? = nil) : Array(String)
  rows = Notification.where(github_user_id: user.github_id.not_nil!).order(id: :asc).all
  rows.select { |row| kind.nil? || row.kind == kind }.map(&.line)
end

private def channel(kind : String) : Array(String)
  Notification.where(github_user_id: Notification::CHANNEL, kind: kind).all.map(&.line)
end

describe Vintage::Notify do
  it "tells the members of the team a revision waits for, and not its author" do
    town = town(policy: POLICY, owners: %w[ana ben])
    change(town)

    told(town.ben).should eq ["V-1 is waiting for approval: Spell out six. Needs 1 approval from @owners, because src/app.rb changed."]
    told(town.ana).should be_empty
    told(town.cho).should be_empty
    channel("approval_needed").size.should eq 1
  end

  it "names nobody for an approval any member with write access can give, and still tells the channel" do
    town = town()
    change(town)

    Notification.where { github_user_id != 0 }.count.should eq 0
    channel("approval_needed").size.should eq 1
  end

  it "tells an event once, however often it is reported" do
    town = town(policy: POLICY, owners: %w[ben])
    review = change(town)
    2.times { Vintage::Notify.approval_needed(review, revision(review), town.organization) }

    told(town.ben).size.should eq 1
    channel("approval_needed").size.should eq 1
  end

  it "tells nobody who cannot read the repository" do
    town = town(policy: POLICY, owners: %w[ben cho])
    Vintage::Hosts.current = DenyingHost.new(Vintage::Hosts.current.as(Vintage::Hosts::Local), ["cho"])
    change(town)

    told(town.ben).size.should eq 1
    told(town.cho).should be_empty
  end

  it "tells the author about a comment, and the person who asked about the answer" do
    town = town()
    review = change(town)
    opener = Vintage::Threads::Open.new
    thread = opener.call(review, revision(review), Fixtures.author(town.ben), "Why six?")
    told(town.ana, "comment").should eq ["ben commented on V-1: Spell out six."]
    told(town.ben, "comment").should be_empty

    opener.reply(review, thread, Fixtures.author(town.ana), "Because it reads better.")
    told(town.ben, "comment").should eq ["ana commented on V-1: Spell out six."]
    told(town.ana, "comment").size.should eq 1
  end

  it "tells an agent's supervisor about a comment on the agent's review" do
    town = town()
    agent, _token = Fixtures.agent(town.organization, town.ana)
    town.workshop.commit("six", "Spell out six", {"src/app.rb" => app("line six")}, from: "main")
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "six", "Spell out six")
    review = Review.find_by!(number: 1)

    Vintage::Threads::Open.new.call(review, revision(review), Fixtures.author(town.ben), "Why six?")
    told(town.ana, "comment").size.should eq 1
  end

  it "tells the author when the last approval arrives, and not the approver" do
    town = town()
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)

    told(town.ana, "approved").should eq ["V-1 has its approvals: Spell out six."]
    told(town.ben, "approved").should be_empty
  end

  it "says nothing about an approval that leaves the review waiting" do
    town = town(policy: POLICY, owners: %w[cho])
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)

    told(town.ana, "approved").should be_empty
  end

  it "tells the author and whoever asked when a review lands" do
    town = town()
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)
    Vintage::Landing::Queue.request(town.organization, Review.find!(review.id.not_nil!), town.repository, "@cho")

    line = "V-1 landed on main as #{town.workshop.tip("main").not_nil![0, 7]}: Spell out six."
    told(town.ana, "landed").should eq [line]
    told(town.cho, "landed").should eq [line]
    told(town.ben, "landed").should be_empty
  end

  it "tells them when it did not land, with the reason" do
    town = town(ci: false)
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)
    Vintage::Landing::Queue.request(town.organization, Review.find!(review.id.not_nil!), town.repository, "cho")
    entry = LandingEntry.find_by!(review_id: review.id.not_nil!)
    Vintage::Landing::Checks.record(town.repository, entry.merge_sha.not_nil!, "unit", Check::FAILED)
    Vintage::Background.land(town.repository.id.not_nil!)

    told(town.ana, "did_not_land").first.should start_with "V-1 did not land. The check unit failed on"
    told(town.cho, "did_not_land").size.should eq 1
  end

  it "tells them about a conflict" do
    town = town()
    first = change(town)
    second = change(town, "seis", "line seis", "Six in Spanish")
    [first, second].each { |review| Vintage::Reviews::Approve.give(review, revision(review), town.ben) }
    [first, second].each do |review|
      Vintage::Landing::Queue.request(town.organization, Review.find!(review.id.not_nil!), town.repository, "ben")
    end

    told(town.ana, "did_not_land").should eq ["V-2 did not land. It no longer merges into main: src/app.rb conflicts."]
    told(town.ben, "did_not_land").size.should eq 1
  end

  it "tells the supervisor when an agent gives up on a task" do
    town = town()
    agent, _token = Fixtures.agent(town.organization, town.ana)
    town.workshop.commit("six", "Spell out six", {"src/app.rb" => app("line six")}, from: "main")
    Vintage::Agents::Operations.new(agent).submit("acme/platform", "six", "Spell out six")
    review = Review.find_by!(number: 1)
    Vintage::Threads::Open.new.call(review, revision(review), Fixtures.author(town.ben), "Use a constant.", instruct: true)
    task = Vintage::Agents::Tasks.claim(agent.id.not_nil!).not_nil!
    Vintage::Agents::Tasks.fail(task, "The tests do not pass")

    told(town.ana, "agent_stuck").should eq ["refactor-bot gave up on a task for V-1: The tests do not pass"]
    told(town.ben, "agent_stuck").should be_empty
  end

  it "tells whoever landed the commit when the default branch turns red" do
    town = town()
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)
    Vintage::Landing::Queue.request(town.organization, Review.find!(review.id.not_nil!), town.repository, "cho")
    tip = town.workshop.tip("main").not_nil!
    2.times { Vintage::Landing::Health.noticed(Repository.find!(town.repository.id.not_nil!), tip, "deploy") }

    line = "main is failing: the check deploy failed on #{tip[0, 7]}."
    told(town.cho, "red").should eq [line]
    told(town.ana, "red").should be_empty
    channel("red").should eq [line]
  end

  it "counts what is unread and marks it read, for one review or for all" do
    town = town()
    review = change(town)
    Vintage::Threads::Open.new.call(review, revision(review), Fixtures.author(town.ben), "Why six?")
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)
    id = town.ana.github_id
    Vintage::Notify.unread(town.organization, id).should eq 2

    Vintage::Notify.read(town.organization, id, review)
    Vintage::Notify.unread(town.organization, id).should eq 0
    Vintage::Notify.for(town.organization, id.not_nil!).size.should eq 2
  end

  it "removes what is older than it keeps" do
    town = town()
    review = change(town)
    Vintage::Reviews::Approve.give(review, revision(review), town.ben)
    Vintage::Notify.prune(Time.utc + 89.days)
    Notification.count.should be > 0
    Vintage::Notify.prune(Time.utc + 91.days)
    Notification.count.should eq 0
  end
end
