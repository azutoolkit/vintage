require "../../spec_helper"

private SECURITY = Vintage::Semantic::Tag::SECURITY
private API      = Vintage::Semantic::Tag::API
private LOGIC    = Vintage::Semantic::Tag::LOGIC
private TESTS    = Vintage::Semantic::Tag::TESTS
private COMMENTS = Vintage::Semantic::Tag::COMMENTS

private def said(title : String, intent : String = "", why : String = "", claims = [] of {String, String?}) : Vintage::Intent::Said
  Vintage::Intent::Said.new(title, intent, why, claims)
end

private def changed(path : String, *tags : String) : Vintage::Intent::Changed
  Vintage::Intent::Changed.new(path, tags.to_a)
end

private def check(said, files) : Array(Vintage::Intent::Finding)
  Vintage::Intent.check(said, files)
end

describe Vintage::Intent do
  it "flags a typo fix that changes authentication code" do
    found = check(said("Fix typo in README"), [changed("README.md", COMMENTS), changed("src/auth/session.cr", SECURITY, LOGIC)])
    found.size.should eq 1
    found.first.path.should eq "src/auth/session.cr"
    found.first.tag.should eq SECURITY
    found.first.sentence.should eq "The review says it fixes a typo, but src/auth/session.cr changes security-sensitive code."
  end

  it "flags logic in a change that says it only formats" do
    found = check(said("Run the formatter", "Formatting only, no other edits"), [changed("src/billing/invoice.cr", LOGIC)])
    found.map(&.sentence).should eq ["The review says it only changes formatting, but src/billing/invoice.cr changes logic."]
  end

  it "leaves mechanical files alone in a mechanical change" do
    check(said("Fix typo"), [changed("docs/a.md", COMMENTS), changed("spec/a_spec.cr", TESTS)]).should be_empty
  end

  it "does not call a change mechanical when its words say it does something" do
    check(said("Add login rate limits and tests"), [changed("src/web/limits.cr", LOGIC)]).should be_empty
    check(said("Fix crash in the parser"), [changed("src/parser.cr", LOGIC)]).should be_empty
  end

  it "accepts security-sensitive code when the review talks about security" do
    check(said("Harden session tokens"), [changed("src/auth/session.cr", SECURITY)]).should be_empty
    check(said("Speed up the cache", why: "Passwords are hashed once per login"), [changed("src/core/hash.cr", SECURITY)]).should be_empty
  end

  it "flags security-sensitive code the review does not mention" do
    found = check(said("Speed up the cache", "Keep entries for longer"), [changed("src/cache.cr", LOGIC), changed("src/core/verify.cr", SECURITY)])
    found.map(&.path).should eq ["src/core/verify.cr"]
    found.first.sentence.should eq "The review does not say it touches security, but src/core/verify.cr changes security-sensitive code."
  end

  it "accepts a file a claim points at or the words name" do
    claims = [{"Checks the signature before reading", "src/core/verify.cr"}] of {String, String?}
    check(said("Speed up the cache", claims: claims), [changed("src/core/verify.cr", SECURITY)]).should be_empty
    check(said("Speed up the cache", "verify.cr reads less"), [changed("src/core/verify.cr", SECURITY)]).should be_empty
    check(said("Tidy verify"), [changed("src/core/verify.cr", SECURITY)]).should be_empty
  end

  it "flags a public API change the review does not mention, unless it talks about one" do
    files = [changed("src/client.cr", API)]
    check(said("Speed up the cache"), files).map(&.tag).should eq [API]
    check(said("Speed up the cache", "Adds a breaking change to the cache interface"), files).should be_empty
  end

  it "never flags a review that says nothing" do
    check(said("", ""), [changed("src/auth/session.cr", SECURITY)]).should be_empty
  end

  it "matches words on their own, not inside other words" do
    # "author" is not "auth"; "tests" is "test".
    check(said("Credit the author"), [changed("src/auth/x.cr", SECURITY)]).size.should eq 1
    Vintage::Intent.mechanical(said("Update tests")).should eq "only changes tests"
  end

  it "keeps findings for a revision until the review's words change" do
    Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
    ana = Fixtures.user("ana")
    organization = Fixtures.organization("acme", members: [ana], repositories: ["platform"])
    repository = Fixtures.repository(organization, "platform")
    workshop = Fixtures.seeded(repository)
    workshop.commit("typo", "Typo", {"README.md" => "# App\n\nA smal service.\n", "src/auth/session.rb" => "def check\n  true\nend\n"}, from: "main")
    review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "Fix typo in README", "typo").review
    revision = Revision.where(review_id: review.id.not_nil!).first!
    revision.ready?.should be_true
    revision.intent_checked.should eq Vintage::Intent::VERSION
    Vintage::Intent.findings(revision).map(&.path).should eq ["src/auth/session.rb"]

    # The author says what it really does: the revision is checked again, with no new commit.
    Vintage::Reviews::Submit.new.revise(review, Fixtures.author(ana), title: "Fix typo and check sessions")
    fresh = Revision.find!(revision.id.not_nil!)
    fresh.intent_checked.should eq 0
    Vintage::Intent.refresh(fresh, Review.find!(review.id.not_nil!)).should be_empty
    Vintage::Intent.beyond?(fresh).should be_false
  end
end
