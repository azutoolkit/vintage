require "../../spec_helper"

private def hunk(old_start, old_count, new_start, new_count, signed : Array({Vintage::Diff::Kind, String}))
  Vintage::Diff::Hunk.new(old_start, old_count, new_start, new_count, "",
    Vintage::Diff::Hunk.number(signed, old_start, new_start))
end

private def lines(spec : String) : Array({Vintage::Diff::Kind, String})
  spec.chars.map_with_index do |sign, index|
    kind = case sign
           when '+' then Vintage::Diff::Kind::Add
           when '-' then Vintage::Diff::Kind::Del
           else          Vintage::Diff::Kind::Context
           end
    {kind, "line #{index}"}
  end
end

private def body(count : Int32, change : Hash(Int32, String) = {} of Int32 => String) : String
  (1..count).map { |n| change[n]? || "line #{n}" }.join("\n") + "\n"
end

private def setup
  author = Fixtures.user("priya")
  organization = Fixtures.organization("acme", members: [author], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.workshop(repository)
  workshop.commit("main", "Start", {"src/app.rb" => body(30), "src/old.rb" => body(8)})
  workshop.commit("work", "Change", {"src/app.rb" => body(30, {20 => "line twenty"}), "src/old.rb" => body(8, {4 => "four"})}, from: "main")
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(author), "Change things", "work").review
  {author, repository, workshop, review}
end

private def first_revision(review : Review) : Revision
  Revision.find_by!(review_id: review.id.not_nil!, number: 1)
end

private def thread_on(review, author, path, line, side = ReviewThread::NEW_SIDE) : ReviewThread
  Vintage::Threads::Open.new.call(review, first_revision(review), Fixtures.author(author), "Why this?", path, side, line)
end

private def revise(review, author, workshop, files) : Revision
  workshop.commit("work", "More", files)
  Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(author)).revision
end

describe Vintage::Threads::Anchor do
  it "follows a line through the hunks of a later change" do
    # Lines 5 to 11 of the old file; line 8 is replaced by two lines.
    hunks = [hunk(5, 7, 5, 8, lines("   -++   "))]
    follow = ->(line : Int32) { Vintage::Threads::Anchor.follow(hunks, line) }

    follow.call(2).should eq 2   # above the hunk
    follow.call(6).should eq 6   # unchanged inside the hunk
    follow.call(8).should be_nil # the line that was rewritten
    follow.call(9).should eq 10  # unchanged, below the two new lines
    follow.call(40).should eq 41 # below the hunk
  end

  it "counts a hunk that only adds or only removes lines" do
    added = [hunk(5, 0, 6, 2, lines("++"))]
    Vintage::Threads::Anchor.follow(added, 5).should eq 5
    Vintage::Threads::Anchor.follow(added, 6).should eq 8

    removed = [hunk(5, 2, 4, 0, lines("--"))]
    Vintage::Threads::Anchor.follow(removed, 4).should eq 4
    Vintage::Threads::Anchor.follow(removed, 5).should be_nil
    Vintage::Threads::Anchor.follow(removed, 7).should eq 5
  end
end

describe Vintage::Threads::Reanchor do
  it "moves a thread with its line when a new revision adds lines above it" do
    author, _repository, workshop, review = setup
    thread = thread_on(review, author, "src/app.rb", 20)
    thread.snippet.should eq "line twenty"

    second = revise(review, author, workshop, {"src/app.rb" => "# header\n# more\n" + body(30, {20 => "line twenty"})})

    moved = ReviewThread.find!(thread.id.not_nil!)
    moved.revision_id.should eq second.id
    moved.line.should eq 22
    moved.outdated.should be_false
    moved.origin_line.should eq 20
  end

  it "marks a thread outdated when its line is rewritten, and leaves it where it was" do
    author, _repository, workshop, review = setup
    thread = thread_on(review, author, "src/app.rb", 20)

    revise(review, author, workshop, {"src/app.rb" => body(30, {20 => "line 20, written again"})})

    stale = ReviewThread.find!(thread.id.not_nil!)
    stale.outdated.should be_true
    stale.revision_id.should eq first_revision(review).id
    stale.line.should eq 20
  end

  it "follows a file that the new revision renames" do
    author, _repository, workshop, review = setup
    thread = thread_on(review, author, "src/old.rb", 4)

    second = revise(review, author, workshop, {"src/old.rb" => nil, "src/new.rb" => body(8, {4 => "four"})})

    moved = ReviewThread.find!(thread.id.not_nil!)
    moved.path.should eq "src/new.rb"
    moved.line.should eq 4
    moved.revision_id.should eq second.id
    moved.outdated.should be_false
  end

  it "marks a thread outdated when its file is removed" do
    author, _repository, workshop, review = setup
    thread = thread_on(review, author, "src/old.rb", 4)

    revise(review, author, workshop, {"src/old.rb" => nil})

    ReviewThread.find!(thread.id.not_nil!).outdated.should be_true
  end

  it "keeps a thread on a removed line only while the line is still removed" do
    author, _repository, workshop, review = setup
    kept = thread_on(review, author, "src/app.rb", 20, ReviewThread::OLD_SIDE)
    kept.snippet.should eq "line 20"
    dropped = thread_on(review, author, "src/old.rb", 4, ReviewThread::OLD_SIDE)

    # The second revision puts line 4 of old.rb back and still replaces line 20 of app.rb.
    second = revise(review, author, workshop, {"src/old.rb" => body(8, {5 => "five"})})

    still = ReviewThread.find!(kept.id.not_nil!)
    still.revision_id.should eq second.id
    still.outdated.should be_false
    ReviewThread.find!(dropped.id.not_nil!).outdated.should be_true
  end

  it "leaves a thread about the whole change alone" do
    author, _repository, workshop, review = setup
    general = Vintage::Threads::Open.new.call(review, first_revision(review), Fixtures.author(author), "Looks risky overall")

    revise(review, author, workshop, {"src/app.rb" => body(31)})

    same = ReviewThread.find!(general.id.not_nil!)
    same.outdated.should be_false
    same.revision_id.should eq first_revision(review).id
  end
end

describe Vintage::Threads::Open do
  it "refuses a line that is not in the revision's diff, an unknown file and an empty comment" do
    author, _repository, _workshop, review = setup
    open = Vintage::Threads::Open.new
    revision = first_revision(review)
    by = Fixtures.author(author)

    expect_raises(Vintage::Threads::Refused, "Line 1 of src/app.rb is not part of v1's diff") do
      open.call(review, revision, by, "Hm", "src/app.rb", ReviewThread::NEW_SIDE, 1)
    end
    expect_raises(Vintage::Threads::Refused, "README.md is not a file of v1") do
      open.call(review, revision, by, "Hm", "README.md", ReviewThread::NEW_SIDE, 1)
    end
    expect_raises(Vintage::Threads::Refused, "Write something first") { open.call(review, revision, by, "  \n ") }
    expect_raises(Vintage::Threads::Refused, "Name both the file and the line") do
      open.call(review, revision, by, "Hm", "src/app.rb")
    end
    ReviewThread.count.should eq 0
  end
end
