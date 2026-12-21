require "../spec_helper"

HIDING_POLICY = <<-YAML
  default:
    approvals: 1
  rules:
    - name: billing
      when:
        paths: ["billing/**"]
      require:
        approvals: 1
        agent_review: 1
  visibility:
    - paths: ["billing/**"]
      teams: [finance]
  YAML

private SECRET = "rate_card_for_big_customers"

# acme hides `billing/**` from everyone but @finance. priya opens a review that changes a hidden file and an
# open one; fin is in @finance, jonas is not, olga owns the organization.
private record Hide, organization : Organization, repository : Repository, workshop : Vintage::Hosts::Workshop,
  priya : User, fin : User, jonas : User, olga : User, review : Review

private def hide(policy : String = HIDING_POLICY) : Hide
  priya = Fixtures.user("priya")
  fin = Fixtures.user("fin")
  jonas = Fixtures.user("jonas")
  olga = Fixtures.user("olga")
  organization = Fixtures.organization("acme", members: [priya, fin, jonas], admins: [olga], repositories: ["platform"])
  Organization.where(id: organization.id.not_nil!).update_all(policy: policy)
  organization = Organization.find!(organization.id.not_nil!)
  team = Team.new(organization.id.not_nil!, Fixtures.github_id, "finance", "finance")
  team.save!
  TeamMember.new(team.id.not_nil!, fin.github_id.not_nil!, "fin").save!
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("rates", "Rates", {"billing/rates.rb" => "def #{SECRET}\n  42\nend\n", "README.md" => "# Platform\n\nNow with rates.\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(priya), "Add the rate card", "rates").review
  Hide.new(organization, repository, workshop, priya, fin, jonas, olga, review)
end

private def sight(hide : Hide, user : User) : Vintage::Repositories::Visibility
  Vintage::Repositories::Visibility.for(hide.organization, user)
end

describe Vintage::Repositories::Visibility do
  it "hides a path from everyone but the entry's teams and the organization's owners" do
    world = hide()
    sight(world, world.jonas).visible?(world.repository, "billing/rates.rb").should be_false
    sight(world, world.jonas).visible?(world.repository, "README.md").should be_true
    sight(world, world.fin).everything?.should be_true
    sight(world, world.olga).everything?.should be_true
    # A rename out of a hidden directory shows where the file was.
    sight(world, world.jonas).visible?(world.repository, "lib/rates.rb", "billing/rates.rb").should be_false
    # Whoever opened a review sees their own change.
    sight(world, world.priya).visible?(world.repository, "billing/rates.rb").should be_false
    sight(world, world.priya).on(world.review).everything?.should be_true
  end

  it "changes nothing without the section, and keeps an entry to the repositories it names" do
    plain = hide("default:\n  approvals: 1\n")
    sight(plain, plain.jonas).everything?.should be_true
    Database.clean
    scoped = hide("visibility:\n  - paths: [\"billing/**\"]\n    teams: [finance]\n    repositories: [ledger]\n")
    sight(scoped, scoped.jonas).visible?(scoped.repository, "billing/rates.rb").should be_true
  end

  it "gives an agent what the person who answers for it sees" do
    world = hide()
    open_bot, _ = Fixtures.agent(world.organization, world.jonas, "open-bot")
    fin_bot, _ = Fixtures.agent(world.organization, world.fin, "fin-bot")
    Vintage::Repositories::Visibility.for(open_bot).visible?(world.repository, "billing/rates.rb").should be_false
    Vintage::Repositories::Visibility.for(fin_bot).everything?.should be_true
  end

  it "takes hidden paths out of a sentence and leaves the others" do
    world = hide()
    said = "It no longer merges into main: billing/rates.rb and README.md conflict. See billing/rates.rb."
    sight(world, world.jonas).scrub(world.repository, said).should eq "It no longer merges into main: a hidden file and README.md conflict. See a hidden file."
    sight(world, world.fin).scrub(world.repository, said).should eq said
    Vintage::Repositories::Visibility.nobody(world.organization).scrub(nil, said).should_not contain "billing"
  end
end

describe "a review with hidden files" do
  it "shows the diff, the policy's reasons and the threads only to those who may see the file" do
    world = hide()
    revision = Revision.find_by!(review_id: world.review.id.not_nil!, number: 1)
    Vintage::Threads::Open.new.call(world.review, revision, Fixtures.author(world.fin), "Is 42 the agreed rate?", "billing/rates.rb", "new", 2)

    member = Web.get(Web.signed_in_as(world.fin), "/acme/reviews/1")
    member.body.should contain SECRET
    member.body.should contain "billing/rates.rb"
    member.body.should contain "Is 42 the agreed rate?"
    member.body.should_not contain %(id="hidden-files")

    page = Web.get(Web.signed_in_as(world.jonas), "/acme/reviews/1")
    page.status_code.should eq 200
    page.body.should contain "Now with rates."
    page.body.should_not contain SECRET
    page.body.should_not contain "rates.rb"
    page.body.should_not contain "Is 42 the agreed rate?"
    page.body.should contain "1 file is hidden by the organization&#39;s rules. So is 1 thread on it. Someone who sees all of it approves this change."

    Web.get(Web.signed_in_as(world.jonas), "/acme/inbox").body.should_not contain "rates.rb"
    Web.get(Web.signed_in_as(world.fin), "/acme/inbox").body.should contain "rates.rb"

    Web.get(Web.signed_in_as(world.olga), "/acme/reviews/1").body.should contain SECRET
    Web.get(Web.signed_in_as(world.priya), "/acme/reviews/1").body.should contain SECRET
  end

  it "does not open one hidden file alone, or a thread on it" do
    world = hide()
    file = RevisionFile.where(path: "billing/rates.rb").first!
    client = Web.signed_in_as(world.jonas)
    Web.get(client, "/acme/reviews/1?file=#{file.id}").body.should_not contain SECRET
    Web.post(client, "/acme/reviews/1/threads", {"revision" => "1", "body" => "What is here?", "path" => "billing/rates.rb", "line" => "1", "side" => "new"})
    ReviewThread.count.should eq 0
  end

  it "lets only someone who sees every file approve, alone or in a batch" do
    world = hide()
    client = Web.signed_in_as(world.jonas)
    Web.get(client, "/acme/reviews/1").body.should contain "Some files of this revision are hidden from you"
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "1"})
    Web.post(client, "/acme/inbox/approvals", {"reviews" => "1:1"})
    Approval.count.should eq 0
    Web.get(client, "/acme/inbox?show=needs").body.should_not contain "Add the rate card"

    Web.post(Web.signed_in_as(world.fin), "/acme/reviews/1/approvals", {"revision" => "1"})
    Approval.count.should eq 1
  end

  it "keeps the file from an agent whose person may not see it, and its approval from counting" do
    world = hide()
    author, _ = Fixtures.agent(world.organization, world.priya, "rates-bot")
    world.workshop.commit("more", "More rates", {"billing/more.rb" => "def #{SECRET}_two\n  7\nend\n", "notes.md" => "Notes.\n"}, from: "main")
    submitted = Vintage::Agents::Operations.new(author).submit("acme/platform", "more", "More rates", "Adds a second rate.")
    review = Review.find_by!(organization_id: world.organization.id.not_nil!, number: submitted.number)
    revision = Revision.find_by!(review_id: review.id.not_nil!, number: 1)
    Vintage::Threads::Open.new.call(review, revision, Fixtures.author(world.fin), "Why 7?", "billing/more.rb", "new", 2)

    # The author reads its own change.
    Vintage::Agents::Operations.new(author).diff(review.number).files.map(&.path).should contain "billing/more.rb"

    reader, _ = Fixtures.agent(world.organization, world.jonas, "open-bot")
    ops = Vintage::Agents::Operations.new(reader)
    diff = ops.diff(review.number)
    diff.files.map(&.path).should eq ["notes.md"]
    diff.hidden.should eq 1
    expect_raises(Vintage::Agents::Missing) { ops.diff(review.number, "billing/more.rb") }
    feedback = ops.feedback(review.number)
    feedback.threads.should be_empty
    feedback.to_json.should_not contain "more.rb"

    Vintage::Agents::Reviewers.eligible(review).map(&.name).should_not contain "open-bot"
    expect_raises(Vintage::Agents::Refused, /hidden from open-bot/) { Vintage::Agents::Reviewers.request(review, reader, "fin") }

    # A verdict it gave before the rule was written no longer counts.
    AgentVerdict.new(world.organization.id.not_nil!, review.id.not_nil!, revision.id.not_nil!, reader.id.not_nil!, AgentVerdict::APPROVE, "Fine.").save!
    Vintage::Agents::Reviewers.votes({review.id.not_nil! => review}, [revision]).should be_empty
    seeing, _ = Fixtures.agent(world.organization, world.fin, "fin-bot")
    AgentVerdict.new(world.organization.id.not_nil!, review.id.not_nil!, revision.id.not_nil!, seeing.id.not_nil!, AgentVerdict::APPROVE, "Fine.").save!
    Vintage::Agents::Reviewers.votes({review.id.not_nil! => review}, [revision]).values.flatten.should eq ["fin-bot"]
  end

  it "takes hidden paths out of what a person is told and what the channel gets" do
    world = hide()
    SlackRecorder.reset
    line = "V-1 did not land. It no longer merges into main: billing/rates.rb conflicts."
    row = Notification.where(organization_id: world.organization.id.not_nil!).first?
    row = row.not_nil!
    Notification.where(id: row.id.not_nil!).update_all(line: line, github_user_id: world.jonas.github_id.not_nil!)
    Web.get(Web.signed_in_as(world.jonas), "/acme/for-you").body.should contain "a hidden file conflicts."
    Notification.where(id: row.id.not_nil!).update_all(github_user_id: world.fin.github_id.not_nil!)
    Web.get(Web.signed_in_as(world.fin), "/acme/for-you").body.should contain "billing/rates.rb conflicts."
    Vintage::Notify::Slack.text(Notification.find!(row.id.not_nil!)).should_not contain "billing"
  end
end
