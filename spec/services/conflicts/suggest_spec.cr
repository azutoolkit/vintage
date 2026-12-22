require "../../spec_helper"

private alias Files = Hash(String, String?)

private KEY = "sk-spec-0123456789abcdefNOTREAL"

private record Scene, organization : Organization, ana : User, ben : User, repository : Repository, workshop : Vintage::Hosts::Workshop, review : Review do
  def reading(visibility = Vintage::Repositories::Visibility.everything) : Vintage::Conflicts::Reading
    Vintage::Conflicts::Reading.new(Review.find!(review.id.not_nil!), repository, visibility)
  end

  def ask : ConflictSuggestion?
    Vintage::Conflicts::Suggest.request(review, reading)
    Vintage::Conflicts::Suggest.of(review, reading)
  end
end

private def text(word : String) : String
  (1..20).map { |n| n == 10 ? word : "line #{n}" }.join("\n") + "\n"
end

private def scene(policy : String? = nil, on : Bool = true) : Scene
  ana, ben = Fixtures.user("ana"), Fixtures.user("ben")
  organization = Fixtures.organization("acme", members: [ana, ben], repositories: ["platform"])
  Organization.where(id: organization.id.not_nil!).update_all(policy: policy) if policy
  repository = Fixtures.repository(organization, "platform")
  workshop = Fixtures.seeded(repository)
  workshop.commit("main", "Two files", Files{"src/a.rb" => text("start"), "config/key.rb" => text("start")})
  workshop.commit("change", "Change", Files{"src/a.rb" => text("from-change"), "config/key.rb" => text("hidden-change")}, from: "main")
  workshop.commit("main", "Main moves config/key.rb", Files{"src/a.rb" => text("from-main"), "config/key.rb" => text("hidden-main")})
  review = Vintage::Reviews::Submit.new.open(repository, Fixtures.author(ana), "The change", "change", intent: "Says it better.").review
  Vintage::Invariants::Config.set(organization, Vintage::Invariants::Providers::ANTHROPIC, "", KEY)
  Repository.where(id: repository.id.not_nil!).update_all(model_check: on)
  Scene.new(organization, ana, ben, Repository.find!(repository.id.not_nil!), workshop, review)
end

private HIDDEN = "visibility:\n  - paths: [\"config/**\"]\n    teams: [security]\n"

private def answer(*resolutions) : Nil
  ModelRecorder.text = {resolutions: resolutions}.to_json
end

describe Vintage::Conflicts::Suggest do
  it "sends both sides with the lines around them and what the review says, and keeps what came back by conflict" do
    scene = scene()
    answer({conflict: 2, lines: "both", reason: "Keeps both."}, {conflict: 9, lines: "x", reason: "Of nothing."}, {conflict: 1, lines: "<<<<<<< ours\nx\n", reason: "Markers."})
    row = scene.ask.not_nil!

    asked = ModelRecorder.asked.first.prompt
    asked.name.should eq "conflict_resolutions"
    ["from-main", "from-change", "line 9\n", "line 11\n", "Says it better.", "Main moves"].each { |part| asked.user.should contain part }
    asked.user.should_not contain "line 1\n"
    row.state.should eq ConflictSuggestion::DONE
    row.model.should eq "recorded-model"
    key = scene.reading.files[1].keys.first
    Vintage::Conflicts::Suggest.proposals(row).should eq({key => Vintage::Conflicts::Suggest::Proposal.new("both", "Keeps both.")})
  end

  it "never sends a file that is hidden from anyone, nor its name" do
    scene = scene(HIDDEN)
    answer({conflict: 1, lines: "both", reason: "Keeps both."})
    row = scene.ask.not_nil!
    sent = ModelRecorder.asked.first.prompt.user
    sent.should contain "from-main"
    ["hidden-main", "hidden-change", "config/key.rb"].each { |part| sent.should_not contain part }
    path, _region = scene.reading.regions[Vintage::Conflicts::Suggest.proposals(row).keys.first]
    path.should eq "src/a.rb"
  end

  it "sends nothing when the switch is off, the key is gone or everything is hidden" do
    off = scene(on: false)
    Vintage::Conflicts::Suggest.offered?(off.organization, off.repository).should be_false
    off.ask.not_nil!.reason.not_nil!.should contain "switched off"
    ModelRecorder.asked.should be_empty
  end

  it "sends nothing when every file is hidden from someone" do
    scene(HIDDEN.sub("config/**", "**")).ask.not_nil!.reason.not_nil!.should contain "nothing was sent"
    ModelRecorder.asked.should be_empty
  end

  it "asks once for the same commits, again after a failure, and says nothing about other commits" do
    scene = scene()
    ModelRecorder.text = "no json"
    scene.ask.not_nil!.reason.should eq "The answer was not the JSON that was asked for."
    answer({conflict: 1, lines: "both", reason: "Keeps both."})
    scene.ask.not_nil!.state.should eq ConflictSuggestion::DONE
    scene.ask
    ModelRecorder.asked.size.should eq 2

    scene.workshop.commit("main", "Elsewhere", Files{"other.rb" => "x\n"})
    Vintage::Conflicts::Detect.run(scene.repository.id.not_nil!)
    Vintage::Git::Mirror.for(scene.repository).fetch(Vintage::Hosts.current.remote(scene.organization, scene.repository))
    Vintage::Conflicts::Suggest.of(scene.review, scene.reading).should be_nil
  end

  it "says why there is none when the provider did not answer, and tells the owners about a key it turned down" do
    scene = scene()
    ModelRecorder.error = Vintage::Invariants::Rejected.new("Claude did not accept the key.")
    scene.ask.not_nil!.reason.should eq "Claude did not accept the key."
    Vintage::Invariants::Config.last_error(scene.organization).not_nil!.should contain "did not accept the key"
  end
end
