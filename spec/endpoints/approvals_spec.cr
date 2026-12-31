require "../spec_helper"

# The local host, except that the people in `readers` may read every repository and write none.
private class ReadOnlyHost < Vintage::Hosts::Host
  def initialize(@host : Vintage::Hosts::Local, @readers : Array(String))
  end

  def remote(organization : Organization, repository : Repository) : Vintage::Git::Remote
    @host.remote(organization, repository)
  end

  def permission(organization : Organization, repository : Repository, login : String) : Vintage::GitHub::Permission
    @readers.includes?(login) ? Vintage::GitHub::Permission::Read : @host.permission(organization, repository, login)
  end
end

POLICY = <<-YAML
  rules:
    - name: auth-logic
      when:
        paths: ["**/auth/**"]
        tags: [security_sensitive, internal_logic]
      require:
        team: sec-team
        approvals: 1
  YAML

private def person(organization : Organization, login : String, admin = false) : User
  user = Fixtures.user(login)
  Membership.new(organization.id.not_nil!, user.github_id.not_nil!, login, admin ? Membership::ADMIN : Membership::MEMBER).save!
  user
end

private def team(organization : Organization, slug : String, members : Array(User)) : Team
  team = Team.new(organization.id.not_nil!, Fixtures.github_id, slug, slug)
  team.save!
  members.each { |user| TeamMember.new(team.id.not_nil!, user.github_id.not_nil!, user.login.not_nil!).save! }
  team
end

private def setup(policy : String? = POLICY)
  author = Fixtures.user("priya")
  organization = Fixtures.organization("acme", members: [author], repositories: ["platform", "docs"])
  Organization.where(id: organization.id.not_nil!).update_all(policy: policy) if policy
  organization = Organization.find!(organization.id.not_nil!)
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  {author, organization, repository, workshop}
end

private def auth_review(repository, author, workshop, branch = "auth") : Review
  workshop.commit(branch, "Sessions", {"src/auth/session.rb" => "def session(token)\n  verify(token)\nend\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Verify sessions", branch).review
end

private def docs_review(organization, author, title = "Fix a typo") : Review
  repository = Fixtures.repository(organization, "docs")
  workshop = Fixtures.workshop(repository)
  workshop.commit("main", "Start", {"guide.md" => "# Guide\n\nHelo.\n"}) unless workshop.tip("main")
  branch = "typo-#{Review.count}"
  workshop.commit(branch, "Typo", {"guide.md" => "# Guide\n\nHello #{Review.count}.\n"}, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), title, branch).review
end

describe "approving a review" do
  it "says what the policy asks, and counts an approval only from the team it asks for" do
    author, organization, repository, workshop = setup
    mchen = person(organization, "mchen")
    jonas = person(organization, "jonas")
    team(organization, "sec-team", [mchen])
    review = auth_review(repository, author, workshop)

    outsider = Web.signed_in_as(jonas)
    page = Web.get(outsider, "/acme/reviews/1")
    page.body.should contain "Waiting for approval"
    page.body.should contain "Needs 1 approval from @sec-team, because security-sensitive code changed in src/auth/session.rb."
    page.body.should contain "Approve v1"
    page.body.should contain "After yours it still needs 1 approval from @sec-team."

    approved = Web.post(outsider, "/acme/reviews/1/approvals", {"revision" => "1"})
    approved.status_code.should eq 303
    approved.location.should eq "/acme/reviews/1"
    after = Web.get(outsider, "/acme/reviews/1")
    after.body.should contain "You approved v1."
    after.body.should contain "Waiting for approval"
    after.body.should contain "Also approved by @jonas."
    after.body.should contain "Withdraw approval"

    member = Web.signed_in_as(mchen)
    Web.get(member, "/acme/reviews/1").body.should contain "Your approval completes it."
    Web.post(member, "/acme/reviews/1/approvals", {"revision" => "1"})
    done = Web.get(member, "/acme/reviews/1")
    done.body.should contain "Approved by @mchen for @sec-team."
    done.body.should_not contain "Waiting for approval"
    Web.post(member, "/acme/reviews/1/approvals", {"revision" => "1"})
    Approval.count.should eq 2
    Web.get(member, "/acme/inbox").body.should contain %(id="group-approved")
  end

  it "refuses the author, people without write access and strangers" do
    author, organization, repository, workshop = setup
    reader = person(organization, "reader")
    host = Vintage::Hosts.current.as(Vintage::Hosts::Local)
    Vintage::Hosts.current = ReadOnlyHost.new(host, ["reader"])
    review = auth_review(repository, author, workshop)
    stranger = Fixtures.user("hank")
    Fixtures.organization("globex", members: [stranger])

    own = Web.signed_in_as(author)
    Web.get(own, "/acme/reviews/1").body.should contain "You opened this review. Someone else approves it."
    Web.get(own, "/acme/reviews/1").body.should_not contain "Approve v1"
    Web.post(own, "/acme/reviews/1/approvals", {"revision" => "1"}).status_code.should eq 303

    read_only = Web.signed_in_as(reader)
    Web.get(read_only, "/acme/reviews/1").body.should contain "Approving needs write access to acme/platform on GitHub."
    Web.post(read_only, "/acme/reviews/1/approvals", {"revision" => "1"}).status_code.should eq 303
    Web.post(read_only, "/acme/inbox/approvals", {"reviews" => "1:1"}).status_code.should eq 303

    outside = Web.signed_in_as(stranger)
    Web.post(outside, "/acme/reviews/1/approvals", {"revision" => "1"}).status_code.should eq 404
    Web.post(outside, "/acme/reviews/1/approvals/withdraw", {"revision" => "1"}).status_code.should eq 404
    Web.post(outside, "/acme/inbox/approvals", {"reviews" => "1:1"}).status_code.should eq 404

    Approval.count.should eq 0
  end

  it "lets the only member approve a review they opened when the policy says sole_maintainer" do
    author, organization, repository, workshop = setup("sole_maintainer: true\n")
    review = auth_review(repository, author, workshop)

    own = Web.signed_in_as(author)
    page = Web.get(own, "/acme/reviews/1")
    page.body.should contain "Approve v1"
    page.body.should_not contain "You opened this review."
    Web.post(own, "/acme/reviews/1/approvals", {"revision" => "1"}).status_code.should eq 303
    Approval.where(review_id: review.id.not_nil!).count.should eq 1
  end

  it "still refuses the author under sole_maintainer once the organization has a second member" do
    author, organization, repository, workshop = setup("sole_maintainer: true\n")
    person(organization, "jonas")
    review = auth_review(repository, author, workshop)

    own = Web.signed_in_as(author)
    Web.get(own, "/acme/reviews/1").body.should contain "You opened this review. Someone else approves it."
    Web.post(own, "/acme/reviews/1/approvals", {"revision" => "1"}).status_code.should eq 303
    Approval.where(review_id: review.id.not_nil!).count.should eq 0
  end

  it "does not carry an approval over to a revision the person has not seen" do
    author, organization, repository, workshop = setup(nil)
    mchen = person(organization, "mchen")
    review = auth_review(repository, author, workshop)
    client = Web.signed_in_as(mchen)
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "1"})
    Web.get(client, "/acme/reviews/1").body.should contain "Approved by @mchen."

    workshop.commit("auth", "More", {"src/auth/session.rb" => "def session(token)\n  true\nend\n"})
    Web.post(Web.signed_in_as(author), "/acme/reviews/1/revisions")

    # One client serves the whole run (see spec/support/web.cr): signing in again switches the person.
    client = Web.signed_in_as(mchen)
    stale = Web.post(client, "/acme/reviews/1/approvals", {"revision" => "1"})
    stale.status_code.should eq 303
    Approval.count.should eq 1
    page = Web.get(client, "/acme/reviews/1")
    page.body.should contain "v2 arrived since you opened the page"
    page.body.should contain "Waiting for approval"
    page.body.should contain "Approve v2"
    earlier = Web.get(client, "/acme/reviews/1?rev=1")
    earlier.body.should contain "You are reading v1. Approval goes to v2, the latest."
    earlier.body.should_not contain "Approve v2</button>"
  end

  it "takes an approval back" do
    author, organization, repository, workshop = setup(nil)
    mchen = person(organization, "mchen")
    auth_review(repository, author, workshop)
    client = Web.signed_in_as(mchen)
    Web.post(client, "/acme/reviews/1/approvals", {"revision" => "1"})

    Web.post(client, "/acme/reviews/1/approvals/withdraw", {"revision" => "1"}).status_code.should eq 303

    Approval.count.should eq 0
    Web.get(client, "/acme/reviews/1").body.should contain "Waiting for approval"
  end

  it "approves mechanical reviews in one go, and only those" do
    author, organization, repository, workshop = setup
    mchen = person(organization, "mchen")
    team(organization, "sec-team", [mchen])
    risky = auth_review(repository, author, workshop)
    first = docs_review(organization, author, "Typo one")
    second = docs_review(organization, author, "Typo two")
    own = docs_review(organization, mchen, "Typo of my own")
    client = Web.signed_in_as(mchen)

    inbox = Web.get(client, "/acme/inbox")
    inbox.body.should contain "Approve all 2"
    inbox.body.should contain %(value="#{second.number}:1,#{first.number}:1")
    # The row says it is mchen's to approve; the whole of it is in the pill's title and for a screen reader.
    inbox.body.should contain %(title="Needs your approval. In all it needs @sec-team")
    inbox.body.should contain %(title="Needs 1 approval")

    done = Web.post(client, "/acme/inbox/approvals", {"reviews" => "#{risky.number}:1,#{first.number}:1,#{second.number}:9,#{own.number}:1,x:y,99:1"})
    done.status_code.should eq 303

    Approval.all.map(&.review_id).should eq [first.id]
    after = Web.get(client, "/acme/inbox")
    after.body.should contain "Approved 1 review. 4 were left alone"
    after.body.should contain "Approve 1 mechanical review"
  end
end

describe "the policy a review is judged by" do
  it "asks whoever approves a change that does more than it says to say they read that" do
    author, organization, repository, workshop = setup(nil)
    mchen = person(organization, "mchen")
    workshop.commit("typo", "Typo", {"README.md" => "# App\n\nA smal service.\n", "src/app.rb" => "line 1\nline two\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Fix typo in README", "typo").review
    client = Web.signed_in_as(mchen)

    page = Web.get(client, "/acme/reviews/#{review.number}").body
    page.should contain "Intent mismatch in v1"
    page.should contain %(<input type="checkbox" name="acknowledged" value="1" required>)
    page.should contain %(<button class="btn large wide caution" type="submit")
    page.should contain "Approve despite mismatch"
    page.should_not contain %(class="btn primary large wide")
    # The phone bar sends the reader to the form with the tick instead of approving in one tap.
    page.should contain %(<a class="btn caution" href="#approval">Approve despite mismatch</a>)

    Web.post(client, "/acme/reviews/#{review.number}/approvals", {"revision" => "1"}).status_code.should eq 303
    Approval.count.should eq 0
    Web.get(client, "/acme/reviews/#{review.number}").body.should contain "This revision does more than its review says. Tick that you have read that, then approve."

    Web.post(client, "/acme/reviews/#{review.number}/approvals", {"revision" => "1", "acknowledged" => "1"}).status_code.should eq 303
    Approval.count.should eq 1
    Web.get(client, "/acme/reviews/#{review.number}").body.should contain "You approved v1."
  end

  it "asks for no acknowledgement of a change that is what it says" do
    author, organization, repository, workshop = setup
    mchen = person(organization, "mchen")
    team(organization, "sec-team", [mchen])
    review = auth_review(repository, author, workshop)
    client = Web.signed_in_as(mchen)

    page = Web.get(client, "/acme/reviews/#{review.number}").body
    page.should_not contain %(name="acknowledged")
    page.should contain %(<button class="btn primary large wide" type="submit")
    Web.post(client, "/acme/reviews/#{review.number}/approvals", {"revision" => "1"}).status_code.should eq 303
    Approval.count.should eq 1
  end

  it "leaves a mechanical change that does more than it says out of the batch" do
    author, organization, repository, workshop = setup(nil)
    mchen = person(organization, "mchen")
    review = docs_review(organization, author, "Typo one")
    revision = Revision.find_by!(review_id: review.id.not_nil!)
    status = Vintage::Reviews::Standing.of(organization, revision).not_nil!
    Vintage::Reviews::Approve.batchable?(revision, status).should be_true

    finding = Vintage::Intent::Finding.new("guide.md", Vintage::Semantic::Tag::LOGIC, "The review says it fixes a typo, but guide.md changes logic.")
    Revision.where(id: revision.id.not_nil!).update_all(intent_findings: [finding].to_json)
    flagged = Revision.find!(revision.id.not_nil!)
    Vintage::Reviews::Approve.batchable?(flagged, status).should be_false
  end

  it "adds the repository's own rules as they were at the base commit" do
    author, organization, repository, workshop = setup
    mchen = person(organization, "mchen")
    team(organization, "sec-team", [mchen])
    workshop.commit("main", "Rules", {".vintage/policy.yml" => "rules:\n  - name: pairs\n    require:\n      approvals: 2\n"})
    workshop.commit("loosen", "Drop the rules", {".vintage/policy.yml" => "rules: []\n", "src/app.rb" => "line one\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Loosen", "loosen").review

    page = Web.get(Web.signed_in_as(mchen), "/acme/reviews/1")

    page.body.should contain "Needs 2 approvals from a member with write access, because every change needs it."
    page.body.should contain "platform/.vintage/policy.yml"
  end

  it "leaves out a repository policy it cannot read, and says so" do
    author, organization, repository, workshop = setup
    mchen = person(organization, "mchen")
    workshop.commit("main", "Rules", {".vintage/policy.yml" => "rules:\n  - name: x\n    require: {teem: y}\n"})
    workshop.commit("change", "Change", {"src/app.rb" => "line one\n"}, from: "main")
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Change", "change")

    page = Web.get(Web.signed_in_as(mchen), "/acme/reviews/1")

    page.body.should contain "This repository&#39;s .vintage/policy.yml could not be used"
    page.body.should contain "Needs 1 approval from a member with write access."
  end

  it "judges open reviews by the organization's policy as it is now" do
    author, organization, repository, workshop = setup(nil)
    owner = person(organization, "owner", admin: true)
    review = auth_review(repository, author, workshop)
    client = Web.signed_in_as(owner)
    Web.get(client, "/acme/reviews/1").body.should contain "Needs 1 approval from a member with write access."

    saved = Web.post(client, "/acme/settings/policy", {"policy" => POLICY})

    saved.status_code.should eq 303
    page = Web.get(client, "/acme/reviews/1")
    page.body.should contain "Needs 1 approval from @sec-team"
    page.body.should contain "@sec-team is not a team of acme on GitHub"
  end
end

describe "default policy page" do
  it "shows the rules in words to every member, and the editor to owners only" do
    author, organization, repository, workshop = setup
    owner = person(organization, "owner", admin: true)

    member = Web.get(Web.signed_in_as(author), "/acme/settings/policy")
    member.status_code.should eq 200
    member.body.should contain "auth-logic"
    member.body.should contain "Security-sensitive or logic changes in files matching **/auth/**"
    member.body.should contain "1 approval from @sec-team"
    member.body.should contain "Only owners of acme on GitHub can change the policy."
    member.body.should_not contain "Save policy"

    Web.get(Web.signed_in_as(owner), "/acme/settings/policy").body.should contain "Save policy"
    Web.post(Web.signed_in_as(author), "/acme/settings/policy", {"policy" => ""}).status_code.should eq 403
    Organization.find!(organization.id.not_nil!).policy.should eq POLICY
  end

  it "does not save a policy with problems, and keeps the draft to fix" do
    author, organization, repository, workshop = setup
    owner = person(organization, "owner", admin: true)
    client = Web.signed_in_as(owner)
    broken = "rules:\n  - name: auth-logic\n    when: {tags: [securty]}\n    require: {team: sec-team}\n"

    Web.post(client, "/acme/settings/policy", {"policy" => broken}).status_code.should eq 303

    Organization.find!(organization.id.not_nil!).policy.should eq POLICY
    page = Web.get(client, "/acme/settings/policy")
    page.body.should contain "The policy was not saved."
    page.body.should contain "names a tag that does not exist: “securty”"
    page.body.should contain "tags: [securty]"
    Web.get(Web.signed_in_as(author), "/acme/settings/policy").body.should_not contain "securty"

    client = Web.signed_in_as(owner)
    Web.get(client, "/acme/settings/policy").body.should contain "securty"
    Web.post(client, "/acme/settings/policy/discard").status_code.should eq 303
    Web.get(client, "/acme/settings/policy").body.should_not contain "securty"
  end

  it "tries the rules on a review the viewer can read" do
    author, organization, repository, workshop = setup
    owner = person(organization, "owner", admin: true)
    auth_review(repository, author, workshop)

    page = Web.get(Web.signed_in_as(owner), "/acme/settings/policy?review=1")

    page.body.should contain "Needs 1 approval from @sec-team, because security-sensitive code changed in src/auth/session.rb."
    page.body.should contain "auth-logic · 0 of 1"
    Web.get(Web.signed_in_as(owner), "/acme/settings/policy?review=99").status_code.should eq 200
  end

  it "is not there for people outside the organization" do
    setup
    stranger = Fixtures.user("hank")
    Fixtures.organization("globex", members: [stranger])

    Web.get(Web.signed_in_as(stranger), "/acme/settings/policy").status_code.should eq 404
    Web.post(Web.signed_in_as(stranger), "/acme/settings/policy", {"policy" => ""}).status_code.should eq 404
  end
end
