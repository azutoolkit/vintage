require "../../spec_helper"

private record Yard, organization : Organization, ana : User, repository : Repository, workshop : Vintage::Hosts::Workshop

private def yard : Yard
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  ana = Fixtures.user("ana")
  organization = Fixtures.organization("acme", members: [ana], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  Yard.new(organization, ana, repository, Fixtures.seeded(repository))
end

private alias Files = Hash(String, String?)

# What the page reads once `main` and a review's branch went their own ways from `before`.
private def reading(yard : Yard, before : Files, main : Files, change : Files,
                    visibility = Vintage::Repositories::Visibility.everything) : Vintage::Conflicts::Reading
  yard.workshop.commit("main", "Start", before)
  yard.workshop.commit("change", "The change", change, from: "main")
  yard.workshop.commit("main", "Main moves", main)
  read(yard, visibility)
end

private def read(yard : Yard, visibility = Vintage::Repositories::Visibility.everything) : Vintage::Conflicts::Reading
  review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "The change", "change").review
  Vintage::Conflicts::Reading.new(Review.find!(review.id.not_nil!), yard.repository, visibility)
end

private def numbered(changes = {} of Int32 => String, last : String = "\n") : String
  (1..30).map { |n| changes[n]? || "line #{n}" }.join("\n") + last
end

private def git(yard : Yard, *args) : String
  Vintage::Git::Command.run(args.to_a, dir: yard.workshop.path)
end

describe Vintage::Conflicts::Reading do
  it "takes each conflict apart and knows its lines on both sides" do
    found = reading(yard, Files{"a.txt" => numbered},
      Files{"a.txt" => numbered({5 => "five\nand a half", 20 => "twenty", 28 => "main only"})},
      Files{"a.txt" => numbered({1 => "top\nadded\nadded too", 5 => "cinq", 12 => "change only", 20 => "vingt"})})
    found.files.map(&.merged.path).should eq ["a.txt"]
    first, second = found.files.first.merged.regions
    {first.before, first.main, first.change}.should eq({"line 5\n", "five\nand a half\n", "cinq\n"})
    {first.main_start, first.change_start}.should eq({5, 7})
    {second.before, second.main, second.change}.should eq({"line 20\n", "twenty\n", "vingt\n"})
    {second.main_start, second.change_start}.should eq({21, 22})
    found.clean?.should be_false

    # With every region answered by main, the rest is what Git merged: both sides' other edits are in it.
    merged = found.files.first.merged.parts.map { |part| part.is_a?(String) ? part : part.main }.join
    merged.should eq numbered({1 => "top\nadded\nadded too", 5 => "five\nand a half", 12 => "change only", 20 => "twenty", 28 => "main only"})
  end

  it "does not take conflict markers in a file for Git's own" do
    marked = "<<<<<<< ours\nmine\n||||||| base\n=======\nyours\n>>>>>>> theirs\n" + "=" * 32 + "\n" + "<" * 70 + "\n"
    found = reading(yard, Files{"a.txt" => "one\n" + marked + "two\n"},
      Files{"a.txt" => "uno\n" + marked + "two\n"}, Files{"a.txt" => "un\n" + marked + "two\n"})
    parts = found.files.first.merged.parts
    parts.size.should eq 2
    parts[0].as(Vintage::Conflicts::Region).main.should eq "uno\n"
    parts[1].should eq marked + "two\n"
  end

  it "keeps Windows line ends and says which side did not end its last line" do
    found = reading(yard, Files{"a.txt" => "one\r\ntwo\r\n"}, Files{"a.txt" => "one\r\ndos"}, Files{"a.txt" => "one\r\ndeux\r\n"})
    region = found.files.first.merged.regions.first
    region.main.should eq "dos"
    region.change.should eq "deux\r\n"
    region.main_start.should eq 2
  end

  it "shows a file both sides added" do
    found = reading(yard, Files{"b.txt" => "b\n"}, Files{"a.txt" => "main\n"}, Files{"a.txt" => "change\n"})
    region = found.files.first.merged.regions.first
    {region.before, region.main, region.change}.should eq({"", "main\n", "change\n"})
  end

  it "follows a file the change renamed" do
    yard = yard()
    yard.workshop.commit("main", "Start", Files{"old.txt" => numbered})
    yard.workshop.commit("change", "Rename", Files{"old.txt" => nil, "new.txt" => numbered({5 => "cinq"})}, from: "main")
    sha = yard.workshop.commit("main", "Five", Files{"old.txt" => numbered({5 => "five"})})
    file = read(yard).files.first
    file.merged.path.should eq "new.txt"
    file.evidence.first.sources.map(&.sha).should eq [sha]
  end

  it "says why a file cannot be shown as lines" do
    yard = yard()
    found = reading(yard,
      Files{"gone.txt" => "one\n", "image.bin" => "a\0b", "latin.txt" => "caf\n", "big.txt" => "one\n"},
      Files{"gone.txt" => nil, "image.bin" => "a\0c", "latin.txt" => String.new(Bytes[0x63, 0xe9, 0x0a]), "big.txt" => "x" * 1_048_577},
      Files{"gone.txt" => "two\n", "image.bin" => "a\0d", "latin.txt" => "cafe\n", "big.txt" => "two\n"})
    said = found.files.to_h { |file| {file.merged.path, file.merged.refusal} }
    said["gone.txt"].should contain "deleted, renamed or replaced"
    said["image.bin"].should eq "It is not a text file."
    said["latin.txt"].should eq "It is not a text file."
    said["big.txt"].should eq "It is larger than 1 MB."
    found.files.all?(&.merged.regions.empty?).should be_true
  end

  it "refuses links" do
    yard = yard()
    targets = ["one", "two", "three"].map { |name| Vintage::Git::Command.run(["hash-object", "-w", "--stdin"], dir: yard.workshop.path, input: name).strip }
    commit = ->(oid : String, parent : String) do
      tree = Vintage::Git::Command.run(["mktree"], dir: yard.workshop.path, input: "120000 blob #{oid}\tlink\n").strip
      env = {"GIT_AUTHOR_NAME" => "a", "GIT_AUTHOR_EMAIL" => "a@example.test", "GIT_COMMITTER_NAME" => "a", "GIT_COMMITTER_EMAIL" => "a@example.test"}
      Vintage::Git::Command.run(["commit-tree", tree, "-p", parent, "-m", "link"], dir: yard.workshop.path, env: env).strip
    end
    start = commit.call(targets[0], yard.workshop.tip("main").not_nil!)
    git(yard, "update-ref", "refs/heads/main", commit.call(targets[1], start))
    git(yard, "update-ref", "refs/heads/change", commit.call(targets[2], start))
    read(yard).files.first.merged.refusal.should contain "link or a submodule"
  end

  it "names the review and the commits that wrote main's side, and not older ones" do
    yard = yard()
    yard.workshop.commit("main", "Start", Files{"a.txt" => numbered})
    yard.workshop.commit("change", "The change", Files{"a.txt" => numbered({5 => "cinq", 20 => "vingt"})}, from: "main")
    landed = yard.workshop.commit("main", "Five", Files{"a.txt" => numbered({5 => "five"})})
    pushed = yard.workshop.commit("main", "Drop twenty", Files{"a.txt" => numbered({5 => "five"}).sub("line 20\n", "")})
    other = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Say five", landed).review
    revision = Revision.find_by!(review_id: other.id.not_nil!)
    entry = LandingEntry.new(yard.organization.id.not_nil!, yard.repository.id.not_nil!, other.id.not_nil!, revision.id.not_nil!, "ana")
    entry.landed_sha = landed
    entry.save!

    first, second = read(yard).files.first.evidence
    first.exact.should be_true
    first.sources.map { |source| {source.sha, source.review.try(&.title)} }.should eq [{landed, "Say five"}]
    # Lines that are gone have nobody to blame: every commit that changed the file since is named instead.
    second.exact.should be_false
    second.sources.map(&.sha).should eq [pushed, landed]
  end

  it "marks the lines each side did not start from" do
    region = Vintage::Conflicts::Region.new("a\nb\nc\n", "a\nx\nc\n", "a\nb\nc\nd\n")
    region.added(region.main).should eq Set{1}
    region.added(region.change).should eq Set{3}
  end

  it "says when there is nothing to resolve, and when the review is over" do
    yard = yard()
    found = reading(yard, Files{"a.txt" => "one\n"}, Files{"b.txt" => "b\n"}, Files{"a.txt" => "two\n"})
    found.clean?.should be_true
    review = Review.find_by!(title: "The change")
    Vintage::Reviews::Close.run(review, "ana")
    over = Vintage::Conflicts::Reading.new(Review.find!(review.id.not_nil!), yard.repository, Vintage::Repositories::Visibility.everything)
    over.clean?.should be_false
    over.problem.should eq "This review is closed."
  end
end
