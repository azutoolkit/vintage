require "../../spec_helper"

private def setup
  mchen = Fixtures.user("mchen")
  organization = Fixtures.organization("acme", members: [mchen], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  {mchen, organization, repository, workshop}
end

private def changed_app : String
  (1..12).map { |n| n == 5 ? "line five" : "line #{n}" }.join("\n") + "\n"
end

describe Vintage::Reviews::Submit do
  it "opens a review for a branch and reads its diff" do
    mchen, organization, repository, workshop = setup
    head = workshop.commit("feature/five", "Spell out five", {"src/app.rb" => changed_app, "NOTES.md" => "why\n"}, from: "main")

    result = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "  Spell out five ", "feature/five",
      intent: "Line 5 reads as a word.", why: "Style guide.")

    review = Review.find!(result.review.id)
    review.number.should eq 1
    review.label.should eq "V-1"
    review.title.should eq "Spell out five"
    review.author_name.should eq "mchen"
    review.source_ref.should eq "feature/five"
    review.base_ref.should eq "main"
    review.revision_count.should eq 1

    revision = Revision.find!(result.revision.id)
    revision.state.should eq Revision::READY
    revision.head_sha.should eq head
    revision.base_sha.should eq workshop.tip("main")
    {revision.files_count, revision.additions, revision.deletions}.should eq({2, 2, 1})

    files = RevisionFile.where(revision_id: revision.id.not_nil!).order(position: :asc).all
    files.map(&.path).should eq ["NOTES.md", "src/app.rb"]
    files.last.to_change.hunks.first.lines.select(&.kind.add?).map(&.text).should eq ["line five"]
  end

  it "numbers reviews per organization" do
    mchen, organization, repository, workshop = setup
    other = Fixtures.organization("globex", members: [mchen], repositories: ["reactor"])
    reactor = Fixtures.repository(other, "reactor")
    Fixtures.seeded(reactor).commit("fix", "Fix", {"a.txt" => "a\n"}, from: "main")
    workshop.commit("one", "One", {"a.txt" => "a\n"}, from: "main")
    workshop.commit("two", "Two", {"b.txt" => "b\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new

    submit.open(repository, Fixtures.author(mchen), "One", "one").review.number.should eq 1
    submit.open(repository, Fixtures.author(mchen), "Two", "two").review.number.should eq 2
    submit.open(reactor, Fixtures.author(mchen), "Fix", "fix").review.number.should eq 1
  end

  it "compares with the merge base, not with the tip of a target that moved on" do
    mchen, organization, repository, workshop = setup
    fork = workshop.tip("main")
    workshop.commit("feature", "Mine", {"mine.txt" => "mine\n"}, from: "main")
    workshop.commit("main", "Theirs", {"theirs.txt" => "theirs\n"})

    result = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Mine", "feature")

    revision = Revision.find!(result.revision.id)
    revision.base_sha.should eq fork
    RevisionFile.where(revision_id: revision.id.not_nil!).all.map(&.path).should eq ["mine.txt"]
  end

  it "accepts a commit id, also one no branch points at" do
    mchen, organization, repository, workshop = setup
    head = workshop.commit("temp", "Detached", {"a.txt" => "a\n"}, from: "main")

    result = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "By commit", head)

    Review.find!(result.review.id).source_ref.should be_nil
    Revision.find!(result.revision.id).head_sha.should eq head
  end

  it "adds a revision when the branch moved, and keeps the first one" do
    mchen, organization, repository, workshop = setup
    first = workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "A", "feature").review
    second = workshop.commit("feature", "Two", {"a.txt" => "2\n", "b.txt" => "b\n"})

    result = submit.revise(Review.find!(review.id), Fixtures.author(mchen))

    result.revision.number.should eq 2
    revisions = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    revisions.map(&.head_sha).should eq [first, second]
    revisions.map(&.state).should eq [Revision::READY, Revision::READY]
    revisions.map(&.files_count).should eq [1, 2]
    Review.find!(review.id).revision_count.should eq 2
  end

  it "adds nothing when asked for the branch's tip and the branch has not moved" do
    mchen, organization, repository, workshop = setup
    first = workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "A", "feature").review
    olga = Fixtures.user("olga")

    result = submit.revise(Review.find!(review.id), Fixtures.author(olga))

    result.revision.number.should eq 1
    revisions = Revision.where(review_id: review.id.not_nil!).all
    revisions.map(&.head_sha).should eq [first]
    revisions.map(&.state).should eq [Revision::READY]
    revisions.first.author_name.should eq "mchen"
    Review.find!(review.id).revision_count.should eq 1
  end

  it "says why a revision could not be read" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    workshop.commit("orphan", "Unrelated history", {"x.txt" => "x\n"})
    submit = Vintage::Reviews::Submit.new
    author = Fixtures.author(mchen)

    missing = submit.open(repository, author, "Missing", "not-pushed").revision
    Revision.find!(missing.id).state.should eq Revision::FAILED
    Revision.find!(missing.id).error.not_nil!.should contain "no branch “not-pushed”"

    nothing = submit.open(repository, author, "Nothing new", "feature", base: "feature-target").revision
    Revision.find!(nothing.id).error.not_nil!.should contain "no branch “feature-target”"

    unrelated = submit.open(repository, author, "Orphan", "orphan").revision
    Revision.find!(unrelated.id).error.not_nil!.should contain "shares no history"

    gone = submit.open(repository, author, "Unknown commit", "0123456789abcdef0123456789abcdef01234567").revision
    Revision.find!(gone.id).error.not_nil!.should contain "Push it first"
  end

  it "refuses a commit that is already a revision, by name" do
    mchen, _organization, repository, workshop = setup
    head = workshop.commit("feature", "Five", {"src/app.rb" => changed_app}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "Five", "feature").review

    expect_raises(Vintage::Reviews::Refused, "Commit #{head[0, 7]} is already v1 of V-1") do
      submit.revise(Review.find!(review.id), Fixtures.author(mchen), head)
    end
    Revision.where(review_id: review.id.not_nil!).count.should eq 1
  end

  it "reads a failed revision again once the branch exists" do
    mchen, organization, repository, workshop = setup
    revision = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(mchen), "Late push", "late").revision
    Revision.find!(revision.id).state.should eq Revision::FAILED

    workshop.commit("late", "Now pushed", {"a.txt" => "a\n"}, from: "main")
    Vintage::Revisions::Derive.new.run(revision.id.not_nil!)

    read = Revision.find!(revision.id)
    read.state.should eq Revision::READY
    read.error.should be_nil
    read.files_count.should eq 1
  end

  it "refuses what cannot be a review" do
    mchen, organization, repository, workshop = setup
    submit = Vintage::Reviews::Submit.new
    author = Fixtures.author(mchen)

    {
      {"", "feature", ""}          => "title",
      {"T", "", ""}                => "Name the branch",
      {"T", "--upload-pack=x", ""} => "not a branch name",
      {"T", "abc1234", ""}         => "full 40-character",
      {"T", "feature", "a..b"}     => "not a branch name",
      {"T", "main", ""}            => "same branch",
      {"T" * 201, "feature", ""}   => "under 200",
    }.each do |(title, head, base), reason|
      error = expect_raises(Vintage::Reviews::Refused) { submit.open(repository, author, title, head, base) }
      error.message.not_nil!.should contain reason
    end
    Review.count.should eq 0

    Repository.where(id: repository.id.not_nil!).update_all(state: Repository::REMOVED)
    expect_raises(Vintage::Reviews::Refused) { submit.open(Repository.find!(repository.id), author, "T", "feature") }
  end

  it "takes no revision for a review that is closed" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "A", "feature").review
    Review.find!(review.id).update!(status: Review::CLOSED)

    expect_raises(Vintage::Reviews::Refused) { submit.revise(Review.find!(review.id), Fixtures.author(mchen)) }
  end
end

describe Vintage::Revisions::Compare do
  it "shows only what changed between two revisions" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature", "One", {"a.txt" => "one\n", "b.txt" => "same\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "A", "feature").review
    workshop.commit("feature", "Two", {"a.txt" => "one\ntwo\n"})
    submit.revise(Review.find!(review.id), Fixtures.author(mchen))
    first, second = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all

    result = Vintage::Revisions::Compare.new.between(repository, first, second)

    result.base_moved.should be_false
    result.files.map(&.path).should eq ["a.txt"]
    result.files.first.hunks.first.lines.select(&.kind.add?).map(&.text).should eq ["two"]
  end

  it "leaves out files the review does not touch when the author rebased" do
    mchen, organization, repository, workshop = setup
    workshop.commit("feature", "One", {"a.txt" => "one\n"}, from: "main")
    submit = Vintage::Reviews::Submit.new
    review = submit.open(repository, Fixtures.author(mchen), "A", "feature").review
    workshop.commit("main", "Unrelated work on main", {"unrelated.txt" => "u\n"})
    workshop.delete_branch("feature")
    workshop.commit("feature", "One, rebased and extended", {"a.txt" => "one\nmore\n"}, from: "main")
    submit.revise(Review.find!(review.id), Fixtures.author(mchen))
    first, second = Revision.where(review_id: review.id.not_nil!).order(number: :asc).all
    second.state.should eq Revision::READY

    result = Vintage::Revisions::Compare.new.between(repository, first, second)

    result.base_moved.should be_true
    result.files.map(&.path).should eq ["a.txt"]
  end
end
