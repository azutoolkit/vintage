require "../../spec_helper"

private record Yard, organization : Organization, ana : User, ben : User, repository : Repository,
  workshop : Vintage::Hosts::Workshop

private def app(six : String) : String
  (1..12).map { |n| n == 6 ? six : "line #{n}" }.join("\n") + "\n"
end

private def yard : Yard
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  ana = Fixtures.user("ana")
  ben = Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  repository = Fixtures.repository(organization, "platform")
  repository.landing_enabled = true
  repository.save!
  Yard.new(organization, ana, ben, repository, Fixtures.seeded(repository))
end

private def opened(yard : Yard, branch : String, six : String, base : String = "main") : Review
  yard.workshop.commit(branch, "Change #{branch}", {"src/app.rb" => app(six)} of String => String?, from: base)
  Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Change #{branch}", branch, base).review
end

private def push_main(yard : Yard, six : String) : Nil
  yard.workshop.commit("main", "Change main", {"src/app.rb" => app(six)} of String => String?)
end

private def detect(yard : Yard) : Nil
  Vintage::Background.check_conflicts(yard.repository.id.not_nil!)
end

private def conflict(review : Review) : ReviewConflict?
  fresh = Review.find!(review.id.not_nil!)
  Vintage::Conflicts.of(fresh, Vintage::Landing::Queue.target(fresh))
end

private def told(kind : String) : Array(String)
  Notification.where(kind: kind).all.reject { |row| row.github_user_id == Notification::CHANNEL }.map(&.line)
end

describe Vintage::Conflicts::Detect do
  it "says so once the target branch changed the same lines, and tells the author once" do
    yard = yard()
    review = opened(yard, "six", "line six")
    conflict(review).should be_nil
    ReviewConflict.find_by!(review_id: review.id.not_nil!).state.should eq ReviewConflict::CLEAN

    push_main(yard, "line seis")
    detect(yard)
    conflict(review).not_nil!.files.should eq ["src/app.rb"]
    told("conflicts").should eq ["V-1 cannot land as it is: Change six. It no longer merges into main: src/app.rb conflicts."]

    # The branch moves again: still a conflict, and nobody is told a second time.
    push_main(yard, "line sechs")
    detect(yard)
    conflict(review).not_nil!.target_sha.should eq yard.workshop.tip("main")
    told("conflicts").size.should eq 1
  end

  it "finds it when the revision is read, before anyone asks to land" do
    yard = yard()
    yard.workshop.commit("six", "Six", {"src/app.rb" => app("line six")} of String => String?, from: "main")
    push_main(yard, "line seis")
    review = Vintage::Reviews::Submit.new.open(yard.repository, Fixtures.author(yard.ana), "Six", "six").review
    conflict(review).should_not be_nil
    AgentTask.where(review_id: review.id.not_nil!).count.should eq 0
  end

  it "forgets the conflict when the target branch takes the change back" do
    yard = yard()
    review = opened(yard, "six", "line six")
    push_main(yard, "line seis")
    detect(yard)
    push_main(yard, "line 6")
    detect(yard)
    conflict(review).should be_nil
  end

  it "does not hold an older revision's conflict against a newer revision" do
    yard = yard()
    review = opened(yard, "six", "line six")
    push_main(yard, "line seis")
    detect(yard)
    yard.workshop.commit("six", "Leave six alone", {"src/app.rb" => app("line 6")} of String => String?)
    yard.workshop.commit("six", "Another file", {"src/other.rb" => "puts 1\n"} of String => String?)
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id.not_nil!), Fixtures.author(yard.ana))
    conflict(review).should be_nil
  end

  it "looks again after a landing" do
    yard = yard()
    first = opened(yard, "six", "line six")
    second = opened(yard, "seis", "line seis")
    conflict(second).should be_nil
    Vintage::Reviews::Approve.give(first, Vintage::Landing::Queue.target(first).not_nil!, yard.ben)
    Vintage::Landing::Queue.request(yard.organization, Review.find!(first.id.not_nil!), yard.repository, "ben")
    Review.find!(first.id.not_nil!).status.should eq Review::LANDED
    conflict(second).not_nil!.files.should eq ["src/app.rb"]
  end

  it "looks again when a closed review is reopened, and not while it is closed" do
    yard = yard()
    review = opened(yard, "six", "line six")
    Vintage::Reviews::Close.run(Review.find!(review.id.not_nil!), "ana")
    push_main(yard, "line seis")
    detect(yard)
    conflict(review).should be_nil
    told("conflicts").should be_empty
    Vintage::Reviews::Close.reopen(Review.find!(review.id.not_nil!))
    conflict(review).should_not be_nil
  end

  it "merges a stacked review with the branch it is stacked on" do
    yard = yard()
    opened(yard, "six", "line six")
    child = opened(yard, "child", "line six and a half", base: "six")
    push_main(yard, "line seis")
    detect(yard)
    conflict(child).should be_nil
    Vintage::Conflicts::Detect.wanted?(yard.repository, "six").should be_true
    Vintage::Conflicts::Detect.wanted?(yard.repository, "child").should be_false
  end

  it "leaves a review alone whose target branch is gone" do
    yard = yard()
    opened(yard, "six", "line six")
    child = opened(yard, "child", "line six and a half", base: "six")
    Vintage::Git::Command.run(["update-ref", "-d", "refs/heads/six"], dir: yard.workshop.path)
    detect(yard)
    conflict(child).should be_nil
  end
end
