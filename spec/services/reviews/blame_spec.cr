require "../../spec_helper"

private record Scene, mchen : User, organization : Organization, repository : Repository, review : Review,
  revision : Revision, start : String, renamed : String

# main: "Start" by dev, then line 3 changed by priya (landed by review V-1). V-2 changes lines 3 and 6 and adds a file.
private def scene : Scene
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.workshop(repository)
  lines = (1..12).map { |n| "line #{n}" }
  start = workshop.commit("main", "Start", {"README.md" => "# App\n", "src/app.rb" => lines.join("\n") + "\n"}, author: "dev")
  workshop.commit("old", "Three", {"src/app.rb" => lines.join("\n").sub("line 3", "line three") + "\n"}, from: "main", author: "priya")
  earlier = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Spell out three", "old", intent: "Three.", why: "Style.").review
  renamed = workshop.commit("main", "Spell out three", {"src/app.rb" => lines.join("\n").sub("line 3", "line three") + "\n"}, author: "priya")
  entry = LandingEntry.new(organization.id.not_nil!, repository.id.not_nil!, earlier.id.not_nil!, Revision.find_by!(review_id: earlier.id.not_nil!).id.not_nil!, "mchen")
  entry.state = LandingEntry::LANDED
  entry.landed_sha = renamed
  entry.save!

  changed = lines.join("\n").sub("line 3", "line 3 again").sub("line 6", "line six") + "\n"
  workshop.commit("feature", "Change", {"src/app.rb" => changed, "docs/notes.md" => "notes\n"}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Spell out six", "feature", intent: "Six.", why: "Style.").review
  Scene.new(mchen, organization, repository, review, Revision.find_by!(review_id: review.id.not_nil!), start, renamed)
end

private def change(scene : Scene, path : String) : Vintage::Diff::FileChange
  RevisionFile.where(revision_id: scene.revision.id.not_nil!).all.find! { |file| file.path == path }.to_change
end

private def file_id(scene : Scene, path : String) : Int64
  RevisionFile.where(revision_id: scene.revision.id.not_nil!).all.find! { |file| file.path == path }.id.not_nil!
end

describe Vintage::Reviews::Blame do
  it "names the commit and author that last changed each old line, and the review that landed it" do
    scene = scene()

    result = Vintage::Reviews::Blame.of(scene.organization, scene.repository, scene.revision, change(scene, "src/app.rb"))

    result.refusal.should eq ""
    result.lines[2].sha.should eq scene.start
    result.lines[2].author.should eq "dev"
    result.lines[2].summary.should eq "Start"
    result.lines[2].href.should eq ""
    result.lines[3].sha.should eq scene.renamed
    result.lines[3].author.should eq "priya"
    result.lines[3].review.should eq "V-1"
    result.lines[3].href.should eq "/acme/reviews/1"
    result.lines[6].sha.should eq scene.start
    # Only the lines the hunks cover are asked for.
    result.lines.has_key?(12).should be_false
  end

  it "has nothing for an added file and refuses a change past the limit" do
    scene = scene()
    added = change(scene, "docs/notes.md")
    Vintage::Reviews::Blame.offered?(added).should be_false
    Vintage::Reviews::Blame.of(scene.organization, scene.repository, scene.revision, added).lines.should be_empty

    wide = Vintage::Diff::Hunk.new(1, 2001, 1, 2001, "", [] of Vintage::Diff::Line)
    huge = Vintage::Diff::FileChange.new("src/app.rb", nil, Vintage::Diff::Change::MODIFIED, 0, 0, false, false, [wide])
    refused = Vintage::Reviews::Blame.of(scene.organization, scene.repository, scene.revision, huge)
    refused.lines.should be_empty
    refused.refusal.should contain "at most 2000 lines"
  end

  it "refuses a commit or a path that is not one" do
    scene = scene()
    mirror = Vintage::Git::Mirror.for(scene.repository)

    mirror.blame("main", "src/app.rb", [{1, 2}]).should be_empty
    mirror.blame(scene.start, "--help", [{1, 2}]).should be_empty
    mirror.blame(scene.start, "missing.rb", [{1, 2}]).should be_empty
    mirror.blame(scene.start, "src/app.rb", [{1, 2}]).map(&.line).should eq [1, 2]
  end
end

describe "the review page's diff layout and blame" do
  it "draws old beside new when asked, remembers it, and goes back" do
    scene = scene()
    client = Web.signed_in_as(scene.mchen)
    path = "/acme/reviews/#{scene.review.number}"

    Web.get(client, path).body.should_not contain %(class="diff split")
    split = Web.get(client, "#{path}?view=split").body
    split.should contain %(class="diff split")
    split.should contain %(<a href="#{path}?rev=1&amp;view=split#files" aria-current="page")
    User.find!(scene.mchen.id.not_nil!).diff_view.should eq "split"
    # The next page, and another review, open the same way.
    Web.get(client, path).body.should contain %(class="diff split")
    Web.get(client, "/acme/reviews/1").body.should contain %(class="diff split")

    Web.get(client, "#{path}?view=wide").body.should contain %(class="diff split")
    Web.get(client, "#{path}?view=unified").body.should_not contain %(class="diff split")
    Web.get(client, path).body.should_not contain %(class="diff split")
  end

  it "keeps a thread under its line in the split view" do
    scene = scene()
    client = Web.signed_in_as(scene.mchen)
    path = "/acme/reviews/#{scene.review.number}"
    Web.post(client, "#{path}/threads", {"revision" => "1", "body" => "Why six?", "path" => "src/app.rb", "side" => "new", "line" => "6"}).status_code.should eq 303

    body = Web.get(client, "#{path}?view=split").body

    row = "f#{file_id(scene, "src/app.rb")}-R6"
    body.should contain %(data-at="#{row}")
    body.scan(%(id="#{row}")).size.should eq 1
  end

  it "shows blame for the one file asked, and not for an added file or a hidden one" do
    scene = scene()
    client = Web.signed_in_as(scene.mchen)
    path = "/acme/reviews/#{scene.review.number}"
    app = file_id(scene, "src/app.rb")

    plain = Web.get(client, path).body
    plain.should_not contain %(class="b")
    plain.scan(">Blame</a>").size.should eq 1
    plain.should contain %(href="#{path}?rev=1&amp;blame=#{app}#f#{app}")

    blamed = Web.get(client, "#{path}?blame=#{app}").body
    blamed.should contain %(<a class="mono" href="/acme/reviews/1">V-1</a><span class="who">priya</span>)
    blamed.should contain %(<span class="mono">#{scene.start[0, 7]}</span><span class="who">dev</span>)
    blamed.should contain "Hide blame"

    Web.get(client, "#{path}?blame=#{file_id(scene, "docs/notes.md")}").body.should_not contain %(class="b")
    Web.get(client, "#{path}?blame=0").status_code.should eq 200

    # Someone the policy hides src/ from gets no blame for it, whatever the address says.
    ana = Fixtures.user("ana")
    Membership.new(scene.organization.id.not_nil!, ana.github_id.not_nil!, "ana", Membership::MEMBER).save!
    Organization.where(id: scene.organization.id.not_nil!).update_all(policy: "default:\n  approvals: 1\nvisibility:\n  - paths: [\"src/**\"]\n    teams: [security]\n")
    hidden = Web.get(Web.signed_in_as(ana), "#{path}?blame=#{app}").body
    hidden.should_not contain %(class="b")
    hidden.should_not contain "priya"
  end
end
