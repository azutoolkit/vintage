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
end
