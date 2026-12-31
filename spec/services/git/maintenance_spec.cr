require "../../spec_helper"

private def git(mirror : Vintage::Git::Mirror, *args : String) : String
  Vintage::Git::Command.run(args.to_a, dir: mirror.path)
end

private def packs(mirror : Vintage::Git::Mirror) : Int32
  Dir.glob(File.join(mirror.path, "objects", "pack", "*.pack")).size
end

# A mirror that has been fetched `times` times, each fetch leaving a pack (as a fetch of 100 objects or more does).
private def fetched(times : Int32)
  organization = Fixtures.organization("acme", repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  mirror = Vintage::Git::Mirror.for(repository)
  remote = Vintage::Hosts.current.remote(organization, repository)
  mirror.ensure!
  git(mirror, "config", "fetch.unpackLimit", "1")
  times.times do |round|
    workshop.commit("main", "Round #{round}", {"round.txt" => "#{round}\n"})
    mirror.fetch(remote)
  end
  {workshop, mirror, remote}
end

private def many : Int32
  Vintage::Git::Mirror::MAX_PACKS + 1
end

describe Vintage::Git::Maintenance do
  it "leaves a mirror as it is when a fetch brings it past Git's own limit" do
    workshop, mirror, remote = fetched(3)
    git(mirror, "config", "gc.autoPackLimit", "1")
    git(mirror, "config", "gc.autoDetach", "false")
    workshop.commit("main", "One more", {"round.txt" => "more\n"})
    mirror.fetch(remote)
    packs(mirror).should eq 4
  end

  it "repacks a mirror that has collected many packs, and only then" do
    workshop, mirror, remote = fetched(many)
    shown = workshop.commit("feature", "Shown in a review", {"a.txt" => "a\n"}, from: "main")
    mirror.fetch(remote)
    mirror.pin("reviews/1/v1", shown)
    workshop.delete_branch("feature")
    mirror.fetch(remote)

    Vintage::Git::Maintenance.run.should eq 1
    packs(mirror).should eq 1
    mirror.branch("main").should eq workshop.tip("main")
    mirror.commit(shown).should eq shown
    git(mirror, "fsck", "--connectivity-only")
    Vintage::Git::Maintenance.run.should eq 0
  end

  it "keeps for two weeks what no branch reaches any more" do
    workshop, mirror, remote = fetched(many)
    dropped = workshop.commit("feature", "Dropped", {"a.txt" => "a\n"}, from: "main")
    mirror.fetch(remote)
    workshop.delete_branch("feature")
    mirror.fetch(remote)
    mirror.maintain.should be_true
    mirror.commit(dropped).should eq dropped
  end

  it "removes what an interrupted repack left, and not what is being written" do
    _, mirror, _ = fetched(1)
    folder = File.join(mirror.path, "objects", "pack")
    old = {"tmp_pack_Ab12Cd", ".tmp-77-pack-0123.pack"}.map { |name| File.join(folder, name) }
    old.each do |file|
      File.write(file, "half a pack")
      File.touch(file, Time.utc - 1.day)
    end
    File.write(File.join(folder, "tmp_pack_New123"), "being written")

    mirror.maintain.should be_false
    old.each { |file| File.exists?(file).should be_false }
    File.exists?(File.join(folder, "tmp_pack_New123")).should be_true
    packs(mirror).should eq 1
  end

  it "is not held up by the lock of a repack that was killed with its container" do
    _, mirror, _ = fetched(many)
    File.write(File.join(mirror.path, "gc.pid"), "#{Process.pid} #{System.hostname}")
    mirror.maintain.should be_true
  end

  it "leaves a mirror another process is repacking" do
    _, mirror, _ = fetched(many)
    File.open("#{mirror.path}.maintenance.lock", "w") do |lock|
      lock.flock_exclusive { mirror.maintain.should be_false }
    end
    packs(mirror).should eq many
  end

  it "goes on with the next mirror when one is broken, and does nothing without mirrors" do
    _, mirror, _ = fetched(many)
    broken = File.join(File.dirname(mirror.path), "0.git")
    Dir.mkdir_p(broken)
    File.write(File.join(broken, "HEAD"), "nonsense")
    begin
      Vintage::Git::Maintenance.run.should eq 1
    ensure
      FileUtils.rm_rf(broken)
    end
    Vintage::Git::Maintenance.run(File.join(SCRATCH, "no-mirrors")).should eq 0
  end
end
