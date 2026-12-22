require "../spec_helper"
require "openssl/hmac"

private def app(six : String) : String
  (1..12).map { |n| n == 6 ? six : "line #{n}" }.join("\n") + "\n"
end

# V-1 of acme/platform changes a line that main then changes too.
private def conflicting(policy : String? = nil) : {Organization, User, Repository}
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  organization.policy = policy
  organization.save!
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("six", "Spell out six", {"src/app.rb" => app("line six")} of String => String?, from: "main")
  Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Spell out six", "six")
  workshop.commit("main", "Six in Spanish", {"src/app.rb" => app("line seis")} of String => String?)
  {organization, ben, repository}
end

describe "a review that conflicts" do
  it "says so on its page and in the inbox, for a push GitHub told about" do
    _organization, ben, repository = conflicting
    client = Web.signed_in_as(ben)
    Web.get(client, "/acme/reviews/1").body.should_not contain "Does not merge"

    Fixtures.app
    body = {ref: "refs/heads/main", after: Fixtures.workshop(repository).tip("main"), repository: {id: repository.github_id}}.to_json
    signature = "sha256=#{OpenSSL::HMAC.hexdigest(:sha256, "hook-secret", body)}"
    Vintage::Webhooks::Receive.call(body, signature, Random::Secure.hex(8), "push")

    page = Web.get(client, "/acme/reviews/1").body
    page.should contain "Does not merge"
    page.should contain %(title="src/app.rb")
    Web.get(client, "/acme/inbox").body.should contain "Conflicts with main"
  end

  it "does not name a file the viewer may not see" do
    _organization, ben, repository = conflicting("visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    page = Web.get(Web.signed_in_as(ben), "/acme/reviews/1").body
    page.should contain "Does not merge"
    page.should_not contain "src/app.rb"
    page.should contain "1 file is hidden by the organization"
  end
  it "shows both sides, escaped, with who wrote main's and how to resolve it" do
    _organization, ben, repository = conflicting
    Fixtures.workshop(repository).commit("main", "Six <b>in</b> Spanish", {"src/app.rb" => app("<i>seis</i>")} of String => String?)
    client = Web.signed_in_as(ben)
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    Web.get(client, "/acme/reviews/1").body.should contain %(href="/acme/reviews/1/conflicts")

    page = Web.get(client, "/acme/reviews/1/conflicts")
    page.status_code.should eq 200
    body = page.body
    body.should contain "Conflict 1 of 1"
    body.should contain "&lt;i&gt;seis&lt;/i&gt;"
    body.should contain "Six &lt;b&gt;in&lt;/b&gt; Spanish"
    body.should_not contain "<i>seis"
    body.should_not contain "&lt;section"
    body.should contain "Line 6"
    body.should contain "git merge origin/main"
    body.should contain "git switch six"
  end

  it "says nothing about the contents of a hidden file, or what a hidden path is called" do
    _organization, ben, repository = conflicting("visibility:\n  - paths: [\"src/**\"]\n    teams: [sec-team]\n")
    Vintage::Background.check_conflicts(repository.id.not_nil!)
    body = Web.get(Web.signed_in_as(ben), "/acme/reviews/1/conflicts").body
    body.should contain "1 file is hidden by the organization"
    body.should_not contain "src/app.rb"
    body.should_not contain "line seis"
    body.should_not contain "nothing to resolve"
  end

  it "is not there for someone outside the organization" do
    conflicting
    Web.get(Web.signed_in_as(Fixtures.user("eve")), "/acme/reviews/1/conflicts").status_code.should eq 404
    Web.html("/acme/reviews/1/conflicts").status_code.should_not eq 200
  end

  it "quotes a branch name a shell would read as more than a name" do
    _organization, ben, repository = conflicting
    workshop = Fixtures.workshop(repository)
    workshop.commit("six;$(reboot)", "Six again", {"src/app.rb" => app("line VI")} of String => String?, from: "six")
    Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ben), "Six again", "six;$(reboot)")
    Web.get(Web.signed_in_as(ben), "/acme/reviews/2/conflicts").body.should contain "git switch &#39;six;$(reboot)&#39;"
  end
end
