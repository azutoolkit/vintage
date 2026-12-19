require "../../spec_helper"

# Builds a real repository, changes it and returns the parsed diff between main and the change.
private def diff(before : Hash(String, String?), after : Hash(String, String?)) : Array(Vintage::Diff::FileChange)
  organization = Fixtures.organization("acme", repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.workshop(repository)
  workshop.commit("main", "Before", before)
  workshop.commit("change", "After", after, from: "main")
  mirror = Vintage::Git::Mirror.for(repository)
  mirror.fetch(Vintage::Hosts.current.remote(organization, repository))
  base = mirror.branch("main").not_nil!
  head = mirror.branch("change").not_nil!
  Vintage::Diff::Parser.parse(mirror.diff_listing(base, head), mirror.diff_patch(base, head))
end

private def body(lines : Int32) : String
  (1..lines).map { |n| "line #{n}" }.join("\n") + "\n"
end

describe Vintage::Diff::Parser do
  it "reads a modified file into numbered lines" do
    changed = body(12).sub("line 5\n", "line five\nline 5b\n")
    files = diff({"src/app.rb" => body(12)}, {"src/app.rb" => changed})

    files.size.should eq 1
    file = files.first
    file.path.should eq "src/app.rb"
    file.change.should eq Vintage::Diff::Change::MODIFIED
    file.additions.should eq 2
    file.deletions.should eq 1
    hunk = file.hunks.first
    {hunk.old_start, hunk.old_count, hunk.new_start, hunk.new_count}.should eq({2, 7, 2, 8})
    hunk.lines.map { |line| {line.kind.sign, line.old_no, line.new_no, line.text} }.should eq [
      {" ", 2, 2, "line 2"}, {" ", 3, 3, "line 3"}, {" ", 4, 4, "line 4"},
      {"-", 5, nil, "line 5"}, {"+", nil, 5, "line five"}, {"+", nil, 6, "line 5b"},
      {" ", 6, 7, "line 6"}, {" ", 7, 8, "line 7"}, {" ", 8, 9, "line 8"},
    ]
  end

  it "splits distant changes into hunks" do
    changed = body(40).sub("line 3\n", "line three\n").sub("line 30\n", "line thirty\n")
    file = diff({"a.txt" => body(40)}, {"a.txt" => changed}).first
    file.hunks.size.should eq 2
    file.hunks.map(&.new_start).should eq [1, 27]
  end

  it "reads added and deleted files" do
    files = diff({"old.txt" => "bye\n", "keep.txt" => "k\n"}, {"old.txt" => nil, "new.txt" => "hi\nthere\n"})
    added = files.find!(&.path.==("new.txt"))
    deleted = files.find!(&.path.==("old.txt"))
    added.change.should eq Vintage::Diff::Change::ADDED
    added.hunks.first.lines.map(&.new_no).should eq [1, 2]
    deleted.change.should eq Vintage::Diff::Change::DELETED
    deleted.hunks.first.lines.map(&.old_no).should eq [1]
  end

  it "reads a rename with edits and a rename without" do
    files = diff({"lib/old_name.rb" => body(30), "docs/a.md" => body(8)},
      {"lib/old_name.rb" => nil, "lib/new_name.rb" => body(30).sub("line 9\n", "line nine\n"),
       "docs/a.md" => nil, "docs/b.md" => body(8)})

    edited = files.find!(&.path.==("lib/new_name.rb"))
    edited.change.should eq Vintage::Diff::Change::RENAMED
    edited.old_path.should eq "lib/old_name.rb"
    edited.additions.should eq 1
    edited.hunks.size.should eq 1

    moved = files.find!(&.path.==("docs/b.md"))
    moved.change.should eq Vintage::Diff::Change::RENAMED
    moved.old_path.should eq "docs/a.md"
    moved.hunks.should be_empty
    moved.too_large.should be_false
  end

  it "takes paths as they are: spaces, quotes, accents, and a name that looks like a header" do
    names = ["my file.txt", "q\"uote.txt", "héllo wörld.md", "a b/diff --git a b.txt", "tab\there.txt"]
    before = names.to_h { |name| {name, "one\n".as(String?)} }
    after = names.to_h { |name| {name, "two\n".as(String?)} }
    files = diff(before, after)
    files.map(&.path).sort!.should eq names.sort
    files.each { |file| file.hunks.first.lines.map(&.text).should eq ["one", "two"] }
  end

  it "is not fooled by changed lines that look like diff headers" do
    tricky = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1,1 +1,1 @@\n"
    files = diff({"a.txt" => "plain\n", "z.txt" => "z\n"}, {"a.txt" => tricky, "z.txt" => "zz\n"})
    files.size.should eq 2
    files.first.hunks.first.lines.select(&.kind.add?).map(&.text).should eq ["diff --git a/x b/x", "--- a/x", "+++ b/x", "@@ -1,1 +1,1 @@"]
    files.last.path.should eq "z.txt"
  end

  it "marks a missing final newline" do
    file = diff({"a.txt" => "one\ntwo\n"}, {"a.txt" => "one\ntwo"}).first
    file.hunks.first.lines.map(&.kind).should contain Vintage::Diff::Kind::NoNewline
    file.additions.should eq 1
    file.deletions.should eq 1
  end

  it "lists a binary file without lines" do
    file = diff({"logo.png" => "\u0089PNG\u0000\u0001\u0002"}, {"logo.png" => "\u0089PNG\u0000\u0003\u0004\u0005"}).first
    file.binary.should be_true
    file.hunks.should be_empty
    file.too_large.should be_false
  end

  it "keeps the function Git names in a hunk header" do
    inner = (1..12).map { |n| "  step #{n}" }.join("\n") + "\n"
    source = "def first\n#{inner}end\n\ndef second\n#{inner}end\n"
    file = diff({"a.rb" => source}, {"a.rb" => source.sub(/(def second\n(?:  step \d+\n){5})  step 6\n/, "\\1  step six\n")}).first
    file.additions.should eq 1
    file.hunks.first.section.should eq "def second"
  end

  it "drops the lines of a file with too many changes, and cuts very long lines" do
    files = diff({"big.txt" => "start\n", "wide.js" => "a\n"},
      {"big.txt" => body(Vintage::Diff::Parser::MAX_FILE_LINES + 5), "wide.js" => "x" * 5_000 + "\n"})
    big = files.find!(&.path.==("big.txt"))
    big.too_large.should be_true
    big.hunks.should be_empty
    big.additions.should eq Vintage::Diff::Parser::MAX_FILE_LINES + 5

    wide = files.find!(&.path.==("wide.js")).hunks.first.lines.find!(&.kind.add?)
    wide.text.bytesize.should be < 2_100
    wide.text.should end_with Vintage::Diff::Parser::CUT
  end

  it "lists every file without lines when the patch could not be read" do
    listing = ":100644 100644 #{"a" * 40} #{"b" * 40} M\0src/a.rb\0:000000 100644 #{"0" * 40} #{"c" * 40} A\0bin.dat\0" \
              "3\t1\tsrc/a.rb\0-\t-\tbin.dat\0"
    files = Vintage::Diff::Parser.parse(listing, nil)
    files.map { |file| {file.path, file.additions, file.too_large, file.binary} }.should eq [
      {"src/a.rb", 3, true, false}, {"bin.dat", 0, false, true},
    ]
  end

  it "refuses a patch that does not match the listing" do
    listing = ":100644 100644 #{"a" * 40} #{"b" * 40} M\0a\0" + "1\t1\ta\0"
    expect_raises(Vintage::Diff::ParseError) { Vintage::Diff::Parser.parse(listing, "") }
  end

  it "survives a round trip through its stored form" do
    file = diff({"a.txt" => body(12)}, {"a.txt" => body(12).sub("line 5\n", "line five\n")}).first
    stored = Vintage::Diff::FileChange.hunks_json(file.hunks)
    Vintage::Diff::FileChange.hunks_from(JSON.parse(stored.to_json)).should eq file.hunks
  end
end
