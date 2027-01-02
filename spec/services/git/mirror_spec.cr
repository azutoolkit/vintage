require "../../spec_helper"

private def setup
  organization = Fixtures.organization("acme", repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  {organization, repository, workshop, Vintage::Git::Mirror.for(repository)}
end

describe Vintage::Git do
  it "accepts ordinary branch names and refuses what Git would read as something else" do
    %w[main feature/login fix-42 release/1.2.x user@work a.b].each do |name|
      Vintage::Git.branch?(name).should be_true, name
    end
    ["", "-x", "--upload-pack=sh", "a..b", "a b", "a~1", "a^", "a:b", "a?", "a*", "a[", "a\\b", "/a", "a/", "a//b",
     "a.lock", "a.", ".a", "a/.b", "@", "a@{1}", "a\nb", "a\tb"].each do |name|
      Vintage::Git.branch?(name).should be_false, name.inspect
    end
  end
end

describe Vintage::Git::Mirror do
  it "fetches a repository's branches and resolves them" do
    organization, repository, workshop, mirror = setup
    feature = workshop.commit("feature", "Add a file", {"NOTES.md" => "notes\n"}, from: "main")
    remote = Vintage::Hosts.current.remote(organization, repository)

    mirror.exists?.should be_false
    mirror.fetch(remote)

    mirror.branch("feature").should eq feature
    mirror.branch("main").should eq workshop.tip("main")
    mirror.branch("nope").should be_nil
    mirror.commit(feature[0, 12]).should eq feature
    mirror.commit("0" * 40).should be_nil
    mirror.merge_base(feature, workshop.tip("main").not_nil!).should eq workshop.tip("main")
  end

  it "follows a branch that moved and drops one that was deleted" do
    organization, repository, workshop, mirror = setup
    workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    remote = Vintage::Hosts.current.remote(organization, repository)
    mirror.fetch(remote)

    second = workshop.commit("feature", "Two", {"a.txt" => "2\n"})
    workshop.commit("gone", "Short-lived", {"b.txt" => "b\n"}, from: "main")
    mirror.fetch(remote)
    mirror.branch("feature").should eq second
    mirror.branch("gone").should_not be_nil

    workshop.delete_branch("gone")
    mirror.fetch(remote)
    mirror.branch("gone").should be_nil
  end

  it "lays files of one commit over another, also in a mirror named by a relative path" do
    organization, repository, workshop, mirror = setup
    base = workshop.tip("main").not_nil!
    head = workshop.commit("tests", "Add a test", {"spec/app_spec.rb" => "it works\n", "src/app.rb" => "changed\n"}, from: "main")
    mirror.fetch(Vintage::Hosts.current.remote(organization, repository))

    relative = Vintage::Git::Mirror.new(Path[mirror.path].relative_to(Dir.current).to_s)
    relative.path.should_not start_with "/"
    tree = relative.overlay(base, head, ["spec/app_spec.rb"])
    listed = Vintage::Git::Command.run(["ls-tree", "-r", "--name-only", tree], dir: mirror.path).lines
    listed.should contain "spec/app_spec.rb"
    Vintage::Git::Command.run(["show", "#{tree}:src/app.rb"], dir: mirror.path).should_not eq "changed\n"
    Dir.children(mirror.path).none?(&.starts_with?("overlay")).should be_true
    expect_raises(Vintage::Git::Error, /Not every file/) { relative.overlay(base, head, ["spec/gone_spec.rb"]) }
  end

  # Seen on 2027-01-02: the published site of a repository was 581 of its 614 MB, and a small server gave up copying it.
  it "leaves the branch a site is published from out, and follows it while a review or the repository needs it" do
    organization, repository, workshop, mirror = setup
    workshop.commit("gh-pages", "Deploy", {"index.html" => "one\n"}, from: "main")
    workshop.commit("gh-pages-draft", "Draft", {"index.html" => "draft\n"}, from: "main")
    remote = Vintage::Hosts.current.remote(organization, repository)
    mirror.fetch(remote)
    mirror.branch("main").should_not be_nil
    mirror.branch("gh-pages-draft").should_not be_nil
    mirror.branch("gh-pages").should be_nil

    workshop.commit("fix", "Fix the site by hand", {"index.html" => "two\n"}, from: "gh-pages")
    into = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(Fixtures.user("ana")), "Fix the site", "fix", base: "gh-pages").review
    Revision.find_by!(review_id: into.id.not_nil!).state.should eq Revision::READY
    moved = workshop.commit("gh-pages", "Deploy again", {"other.html" => "two\n"})
    mirror.fetch(remote)
    mirror.branch("gh-pages").should eq moved

    Review.where(id: into.id.not_nil!).update_all(status: Review::CLOSED)
    workshop.commit("gh-pages", "Deploy once more", {"other.html" => "three\n"})
    mirror.fetch(remote)
    mirror.branch("gh-pages").should_not eq workshop.tip("gh-pages")

    from = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(Fixtures.user("ben")), "Take the site", "gh-pages").review
    Revision.find_by!(review_id: from.id.not_nil!).state.should eq Revision::READY
    mirror.branch("gh-pages").should eq workshop.tip("gh-pages")
  end

  it "copies a repository whose default branch is the published one" do
    organization, repository, workshop, _ = setup
    workshop.commit("gh-pages", "Deploy", {"index.html" => "one\n"}, from: "main")
    repository.default_branch = "gh-pages"
    repository.save!
    mirror = Vintage::Git::Mirror.for(repository)
    mirror.fetch(Vintage::Hosts.current.remote(organization, repository))
    mirror.branch("gh-pages").should eq workshop.tip("gh-pages")
  end

  it "keeps a pinned commit after its branch is gone" do
    organization, repository, workshop, mirror = setup
    commit = workshop.commit("feature", "One", {"a.txt" => "1\n"}, from: "main")
    remote = Vintage::Hosts.current.remote(organization, repository)
    mirror.fetch(remote)
    mirror.pin("reviews/1/v1", commit)

    workshop.delete_branch("feature")
    mirror.fetch(remote)
    Vintage::Git::Command.run(["gc", "--quiet", "--prune=now"], dir: mirror.path)

    mirror.branch("feature").should be_nil
    mirror.commit(commit).should eq commit
  end

  it "never hands Git a name that reads as an option" do
    _, _, _, mirror = setup
    mirror.ensure!
    mirror.branch("--help").should be_nil
    mirror.commit("--help").should be_nil
    expect_raises(Vintage::Git::Error) { mirror.pin("../escape", "0" * 40) }
  end

  it "says so when Git fails, and when the remote is not there" do
    organization, repository, _, mirror = setup
    missing = Vintage::Git::Remote.new(File.join(SCRATCH, "nowhere.git"), {"GIT_ALLOW_PROTOCOL" => "file"})
    error = expect_raises(Vintage::Git::Error) { mirror.fetch(missing) }
    error.detail.should_not be_empty
  end

  it "cuts off output past the caller's limit" do
    organization, repository, workshop, mirror = setup
    workshop.commit("feature", "Big", {"big.txt" => "x" * 200_000 + "\n"}, from: "main")
    mirror.fetch(Vintage::Hosts.current.remote(organization, repository))
    base = mirror.branch("main").not_nil!
    head = mirror.branch("feature").not_nil!
    expect_raises(Vintage::Git::TooLarge) { mirror.diff_patch(base, head, limit: 10_000) }
  end

  it "merges three texts between marker lines of the size asked for, and leaves no file behind" do
    organization, repository, _workshop, mirror = setup
    mirror.fetch(Vintage::Hosts.current.remote(organization, repository))
    folders = -> { Dir.glob(File.join(Dir.tempdir, "vintage-merge*")).to_set }
    before = folders.call

    mirror.merge_texts("a\r\nours\r\nz", "a\r\nbase\r\nz", "a\r\ntheirs\r\nz", 9)
      .should eq "a\r\n<<<<<<<<< ours\r\nours\r\n||||||||| base\r\nbase\r\n=========\r\ntheirs\r\n>>>>>>>>> theirs\r\nz"
    mirror.merge_texts("one\n", "", "one\n", 9).should eq "one\n"
    expect_raises(Vintage::Git::Error) { mirror.merge_texts("a\0", "b", "c", 9) }
    (folders.call - before).should be_empty
  end
end
