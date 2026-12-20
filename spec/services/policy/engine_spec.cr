require "../../spec_helper"

private def doc(text : String) : Vintage::Policy::Document
  Vintage::Policy::Document.parse(text)
end

private def file(path : String, tags : Array(String), weight = 1) : Vintage::Policy::Engine::Subject
  Vintage::Policy::Engine::Subject.new(path, tags, weight)
end

private def evaluate(organization : String, files, repository : String? = nil) : Vintage::Policy::Requirements
  Vintage::Policy::Engine.evaluate(doc(organization), repository.try { |text| doc(text) }, files)
end

ORG_POLICY = <<-YAML
  rules:
    - name: auth-logic
      when:
        paths: ["**/auth/**"]
        tags: [security_sensitive, internal_logic]
      require: {team: sec-team}
    - name: public-api
      when: {tags: [public_api_change]}
      require: {team: api-owners, approvals: 2}
  YAML

describe Vintage::Policy::Engine do
  it "asks for the teams whose rules match, and says why" do
    files = [
      file("src/auth/token.rs", ["security_sensitive"], 20),
      file("src/auth/mod.rs", ["internal_logic"], 3),
      file("proto/session.proto", ["public_api_change"]),
      file("README.md", ["comments_only"]),
    ]

    needs = evaluate(ORG_POLICY, files).needs

    needs.map(&.team).should eq ["sec-team", "api-owners"]
    needs[0].because.should eq "security-sensitive code changed in src/auth/token.rs and 1 more file"
    needs[0].approvals.should eq 1
    needs[1].because.should eq "the public API changed in proto/session.proto"
    needs[1].approvals.should eq 2
  end

  it "needs both the path and the tag of a rule in the same file" do
    files = [file("src/auth/README.md", ["comments_only"]), file("src/billing/charge.rs", ["internal_logic"])]

    needs = evaluate(ORG_POLICY, files).needs

    needs.size.should eq 1
    needs.first.team.should be_nil
    needs.first.rule.should eq "default"
  end

  it "falls back to one approval from anyone with write access" do
    requirements = evaluate("", [file("a.rb", ["internal_logic"])])

    requirements.needs.map { |need| {need.rule, need.team, need.approvals} }.should eq [{"default", nil, 1}]
    requirements.none?.should be_false
  end

  it "lets a rule waive approval for changes that are only what it names" do
    policy = "rules:\n  - name: docs\n    when: {only_tags: [comments_only, formatting_only]}\n    require: {approvals: 0}\n"

    waived = evaluate(policy, [file("README.md", ["comments_only"]), file("a.rb", ["formatting_only"])])
    waived.none?.should be_true
    waived.waived_by.should eq "docs"

    mixed = evaluate(policy, [file("README.md", ["comments_only"]), file("a.rb", ["internal_logic"])])
    mixed.needs.map(&.rule).should eq ["default"]
    mixed.waived_by.should be_nil
  end

  it "takes the first of the organization's rules without a team" do
    policy = "rules:\n  - {name: two, when: {tags: [internal_logic]}, require: {approvals: 2}}\n  - {name: three, require: {approvals: 3}}\n"

    evaluate(policy, [file("a.rb", ["internal_logic"])]).needs.map { |need| {need.rule, need.approvals} }.should eq [{"two", 2}]
    evaluate(policy, [file("a.md", ["comments_only"])]).needs.map { |need| {need.rule, need.approvals} }.should eq [{"three", 3}]
  end

  it "lets a repository add teams and raise counts, never remove or lower them" do
    files = [file("src/auth/token.rs", ["security_sensitive"]), file("proto/a.proto", ["public_api_change"])]
    loosening = <<-YAML
      default: {approvals: 0}
      rules:
        - {name: relax, require: {approvals: 0}}
        - {name: fewer, when: {tags: [public_api_change]}, require: {team: api-owners, approvals: 1}}
        - {name: wire, when: {paths: ["proto/**"]}, require: {team: data-platform}}
      YAML

    needs = evaluate(ORG_POLICY, files, loosening).needs

    needs.map { |need| {need.team, need.approvals, need.source} }.should eq [
      {"sec-team", 1, "organization"}, {"api-owners", 2, "organization"}, {"data-platform", 1, "repository"},
    ]

    raised = evaluate("", [file("a.rb", ["internal_logic"])], "rules:\n  - {name: pair, require: {approvals: 2}}\n").needs
    raised.map { |need| {need.rule, need.approvals, need.source} }.should eq [{"pair", 2, "repository"}]
    waived = evaluate("", [file("a.rb", ["internal_logic"])], "rules:\n  - {name: none, require: {approvals: 0}}\n")
    waived.needs.map(&.rule).should eq ["default"]
  end

  it "asks for nothing of a change without files, and keeps what it is told went wrong" do
    Vintage::Policy::Engine.evaluate(doc(ORG_POLICY), nil, [] of Vintage::Policy::Engine::Subject, ["broken file"])
      .problems.should eq ["broken file"]
  end
end

private def approval(github_user_id : Int64, login : String) : Approval
  Approval.new(1_i64, 1_i64, github_user_id, login)
end

describe Vintage::Policy::Status do
  teams = Vintage::Policy::Teams.new({"sec-team" => Set{1_i64, 2_i64}, "api-owners" => Set{3_i64}})
  needs = [
    Vintage::Policy::Need.new("auth-logic", "organization", "sec-team", 1, false, "logic changed in a.rs"),
    Vintage::Policy::Need.new("pair", "organization", nil, 2, true, ""),
  ]
  requirements = Vintage::Policy::Requirements.new(needs)

  it "counts an approval for a team only from its members" do
    status = Vintage::Policy::Status.for(requirements, [approval(3, "jonas")], teams)

    status.satisfied?.should be_false
    status.lines[0].met?.should be_false
    status.lines[0].sentence.should eq "Needs 1 approval from @sec-team, because logic changed in a.rs."
    status.lines[1].have.should eq 1
    status.lines[1].sentence.should eq "Needs 2 approvals from a member with write access (1 so far)."
    status.waiting_for.should eq "@sec-team"
    status.anyone_only?.should be_false
  end

  it "is satisfied when every line has what it needs" do
    status = Vintage::Policy::Status.for(requirements, [approval(1, "mchen"), approval(3, "jonas")], teams)

    status.satisfied?.should be_true
    status.lines[0].sentence.should eq "Approved by @mchen for @sec-team."
    status.approved_by?(3_i64).should be_true
    status.approved_by?(9_i64).should be_false
  end

  it "does not count an agent's supervisor for a team unless the rule says so" do
    status = Vintage::Policy::Status.for(requirements, [approval(1, "mchen")], teams, excluded: Set{1_i64})

    status.lines[0].met?.should be_false
    status.lines[1].approvers.should eq ["mchen"]
  end

  it "says when a rule names a team that does not exist, and stays unmet" do
    ghost = Vintage::Policy::Requirements.new([Vintage::Policy::Need.new("x", "organization", "ghosts", 1, false, "")])
    status = Vintage::Policy::Status.for(ghost, [approval(1, "mchen")], teams)

    status.lines[0].unknown_team.should be_true
    status.satisfied?.should be_false
  end

  it "asks for a proof when a matching rule does, from either policy, and never waives it" do
    files = [file("src/app.rb", ["internal_logic"])]
    proved = "rules:\n  - name: prove-logic\n    when: {tags: [internal_logic]}\n    require: {approvals: 0, proof: true}\n"
    asked = evaluate(proved, files)
    asked.proof_rule.should eq "prove-logic"
    asked.needs.should be_empty
    asked.waived_by.should be_nil
    asked.none?.should be_false

    evaluate("rules: []\n", files, proved).proof_rule.should eq "prove-logic"
    evaluate("rules: []\n", files).proof?.should be_false
    evaluate(proved, [file("README.md", ["comments_docs"])]).proof?.should be_false
  end

  it "is satisfied only once a required proof is proved, and says what it waits for" do
    asked = Vintage::Policy::Requirements.new(needs, proof_rule: "prove-logic")
    approvals = [approval(1, "mchen"), approval(3, "jonas")]
    none = Vintage::Policy::Status.for(asked, approvals, teams)
    none.satisfied?.should be_false
    none.waiting_for.should eq "a proof"
    none.anyone_only?.should be_false
    none.sentences.last.should eq "Needs a proof, because rule “prove-logic” asks for one. The change declares none."

    testing = Vintage::Policy::Status::Proven.new(Proof::TESTING, nil)
    Vintage::Policy::Status.for(asked, [approval(3, "jonas")], teams, proven: testing).waiting_for.should eq "@sec-team, a proof"
    failed = Vintage::Policy::Status::Proven.new(Proof::UNPROVED, "The tests pass without the change, so they do not show what it fixes.")
    Vintage::Policy::Status.for(asked, approvals, teams, proven: failed).proof_line.not_nil!.sentence.should end_with "do not show what it fixes."

    proved = Vintage::Policy::Status.for(asked, approvals, teams, proven: Vintage::Policy::Status::Proven.new(Proof::PROVED, "The tests fail without the change and pass with it."))
    proved.satisfied?.should be_true
    proved.sentences.last.should eq "Proved. The tests fail without the change and pass with it."
    # Without a rule asking, a proof changes nothing.
    Vintage::Policy::Status.for(requirements, approvals, teams).satisfied?.should be_true
  end

  it "survives being stored" do
    read = Vintage::Policy::Requirements.read(requirements.to_json).not_nil!
    read.needs.should eq needs
    read.proof?.should be_false
    Vintage::Policy::Requirements.read(Vintage::Policy::Requirements.new(needs, proof_rule: "p").to_json).not_nil!.proof_rule.should eq "p"
    Vintage::Policy::Requirements.read("{nope").should be_nil
    Vintage::Policy::Requirements.read(nil).should be_nil
  end
end

private def revert(organization : String, files, repository : String? = nil) : Vintage::Policy::Requirements
  Vintage::Policy::Engine.evaluate(doc(organization), repository.try { |text| doc(text) }, files, revert: true)
end

REVERTS_POLICY = <<-YAML
  reverts:
    approvals: 0
  rules:
    - name: auth-logic
      when: {paths: ["**/auth/**"]}
      require: {team: sec-team}
    - name: trusted-agents
      when: {only_tags: [internal_logic]}
      require: {approvals: 2, proof: true}
      trust: {approvals: 0, after: 1}
  YAML

describe "Vintage::Policy::Engine, reverts" do
  it "judges a revert like any change until the organization's policy says otherwise" do
    files = [file("src/app.rb", ["internal_logic"])]
    plain = evaluate("default: {approvals: 1}", files)
    asked = revert("default: {approvals: 1}", files)
    asked.needs.map { |need| {need.rule, need.approvals} }.should eq plain.needs.map { |need| {need.rule, need.approvals} }
    asked.waived_by.should be_nil
  end

  it "lets a revert land with no approval, dropping the rule's trust and proof" do
    requirements = revert(REVERTS_POLICY, [file("src/app.rb", ["internal_logic"])])
    requirements.none?.should be_true
    requirements.waived_by.should eq "reverts"
    requirements.trust.should be_nil
    requirements.proof?.should be_false

    # The same files, not a revert: the rule asks for two approvals and a proof.
    other = evaluate(REVERTS_POLICY, [file("src/app.rb", ["internal_logic"])])
    other.needs.map(&.approvals).should eq [2]
    other.proof?.should be_true
  end

  it "still asks for a team" do
    requirements = revert(REVERTS_POLICY, [file("src/auth/token.rb", ["internal_logic"])])
    requirements.teams.should eq ["sec-team"]
    requirements.waived_by.should be_nil
    requirements.none?.should be_false
  end

  it "takes a repository's count only when it raises the organization's" do
    files = [file("src/app.rb", ["internal_logic"])]
    raised = revert(REVERTS_POLICY, files, "reverts: {approvals: 1}")
    raised.needs.map { |need| {need.rule, need.team, need.approvals} }.should eq [{"reverts", nil, 1}]
    raised.needs.first.because.should eq "Vintage built this revert"

    # A repository cannot turn it on for itself.
    alone = revert("default: {approvals: 1}", files, "reverts: {approvals: 0}")
    alone.needs.map(&.approvals).should eq [1]
    alone.waived_by.should be_nil
  end
end

describe "Vintage::Policy::Engine agent_review" do
  policy = "rules:\n  - name: pair\n    when: {tags: [internal_logic]}\n    require: {approvals: 2, agent_review: 1}\n"
  files = [file("src/app.rb", ["internal_logic"])]

  it "keeps agent_review while its rule is the one asking anyone, and drops it otherwise" do
    evaluate(policy, files).agent_review.should eq Vintage::Policy::AgentReviewNeed.new("pair", 1)
    evaluate(policy, [file("README.md", ["comments_only"])]).agent_review.should be_nil
    raised = evaluate(policy, files, "rules:\n  - name: three\n    require: {approvals: 3}\n")
    raised.agent_review.should be_nil
    raised.needs.map(&.approvals).should eq [3]
    revert = Vintage::Policy::Engine.evaluate(doc("reverts: {approvals: 1}\n" + policy), nil, files, revert: true)
    revert.agent_review.should be_nil
  end

  it "counts reviewer agents only on that rule's line, up to its count, and only when allowed" do
    teams = Vintage::Policy::Teams.new({"sec-team" => Set{1_i64}})
    needs = [
      Vintage::Policy::Need.new("sec", "organization", "sec-team", 1, false, ""),
      Vintage::Policy::Need.new("pair", "organization", nil, 2, false, ""),
    ]
    requirements = Vintage::Policy::Requirements.new(needs, agent_review: Vintage::Policy::AgentReviewNeed.new("pair", 1))
    people = [Approval.new(1_i64, 1_i64, 7_i64, "ana")]

    counted = Vintage::Policy::Status.for(requirements, people, teams, agent_votes: ["review-bot", "other-bot"], agents_count: true)
    counted.lines[0].agents.should be_empty
    counted.lines[0].met?.should be_false
    counted.lines[1].agents.should eq ["review-bot"]
    counted.lines[1].met?.should be_true
    counted.lines[1].sentence.should eq "Approved by @ana, agent review-bot."
    counted.counted_agents.should eq ["review-bot"]

    Vintage::Policy::Status.for(requirements, people, teams, agent_votes: ["review-bot"], agents_count: false).lines[1].met?.should be_false
    Vintage::Policy::Status.for(requirements, [] of Approval, teams, agent_votes: ["review-bot"], agents_count: true)
      .lines[1].sentence.should eq "Needs 2 approvals from a member with write access (1 so far)."

    repository = Vintage::Policy::Requirements.new([needs[1].copy_with(source: "repository")],
      agent_review: Vintage::Policy::AgentReviewNeed.new("pair", 1))
    Vintage::Policy::Status.for(repository, people, teams, agent_votes: ["review-bot"], agents_count: true).lines[0].agents.should be_empty
  end
end

describe "Vintage::Policy::Engine beyond_intent" do
  it "matches only the files that go beyond what the review says" do
    policy = "rules:\n  - name: base\n    require: {approvals: 1}\n"
    repository = "rules:\n  - name: says-less\n    when: {beyond_intent: true}\n    require: {approvals: 2}\n"
    plain = [file("src/app.rb", ["internal_logic"], 3)]
    evaluate(policy, plain, repository).needs.map(&.approvals).should eq [1]

    beyond = [file("src/app.rb", ["internal_logic"], 3), Vintage::Policy::Engine::Subject.new("src/auth/x.rb", ["security_sensitive"], 9, true)]
    need = evaluate(policy, beyond, repository).needs.first
    need.rule.should eq "says-less"
    need.approvals.should eq 2
    need.because.should eq "the change goes beyond what it says in src/auth/x.rb"
  end
end
