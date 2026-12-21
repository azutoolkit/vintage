require "../../spec_helper"

private def problems(text : String) : Array(String)
  Vintage::Policy::Document.parse(text)
  [] of String
rescue ex : Vintage::Policy::Invalid
  ex.problems
end

describe Vintage::Policy::Document do
  it "reads rules, their conditions and what they require" do
    document = Vintage::Policy::Document.parse(<<-YAML)
      default:
        approvals: 2
      rules:
        - name: auth-logic
          when:
            paths: ["**/auth/**"]
            tags: [security_sensitive, internal_logic]
          require:
            team: "@sec-team"
            approvals: 1
            supervisor_counts: false
        - name: docs
          when:
            only_tags: comments_only
          require:
            approvals: 0
      YAML

    document.default_approvals.should eq 2
    rule = document.rules.first
    rule.name.should eq "auth-logic"
    rule.paths.should eq ["**/auth/**"]
    rule.tags.should eq ["security_sensitive", "internal_logic"]
    rule.team.should eq "sec-team"
    rule.approvals.should eq 1
    document.rules.last.only_tags.should eq ["comments_only"]
    document.rules.last.approvals.should eq 0
    document.rules.last.team.should be_nil
  end

  it "accepts a bare list of rules, and blank text as the empty policy" do
    Vintage::Policy::Document.parse("- name: a\n  require:\n    team: x\n").rules.map(&.name).should eq ["a"]
    Vintage::Policy::Document.parse("  \n").rules.should be_empty
    Vintage::Policy::Document.parse(nil).default_approvals.should eq 1
    Vintage::Policy::Document.parse("# only a comment\n").rules.should be_empty
  end

  it "refuses what it does not know, so a typo cannot loosen a rule" do
    problems("rules:\n  - name: a\n    wen: {}\n    require: {team: x}\n").join.should contain "does not know: “wen”"
    problems("rules:\n  - name: a\n    when: {tags: [security]}\n    require: {team: x}\n").join.should contain "tag that does not exist"
    problems("rules:\n  - name: a\n    when: {path: [x]}\n    require: {team: x}\n").join.should contain "“path”"
    problems("rulez: []\n").join.should contain "“rulez”"
    problems("rules:\n  - name: a\n    require: {teams: x}\n").join.should contain "“teams”"
    problems("rules:\n  - name: a\n    require: {proof: yes please}\n").join.should contain "“proof” of rule “a” must be true or false"
  end

  it "reads a rule that asks for a proof" do
    rule = Vintage::Policy::Document.parse("rules:\n  - name: logic\n    when: {tags: [internal_logic]}\n    require: {proof: true}\n").rules.first
    rule.proof.should be_true
    rule.approvals.should eq 1
    Vintage::Policy::Describe.then(rule).should eq "1 approval from a member with write access, and a proved revision"
    Vintage::Policy::Document.parse("rules:\n  - name: a\n    require: {team: x}\n").rules.first.proof.should be_false
  end

  it "refuses rules that could not mean anything" do
    problems("rules:\n  - name: Bad Name\n    require: {team: x}\n").join.should contain "needs a “name”"
    problems("rules:\n  - name: a\n").join.should contain "needs a “require”"
    problems("rules:\n  - name: a\n    require: {team: x, approvals: 0}\n").join.should contain "from 1 to 10"
    problems("rules:\n  - name: a\n    require: {approvals: 11}\n").join.should contain "from 0 to 10"
    problems("rules:\n  - name: a\n    require: {team: 'not a slug'}\n").join.should contain "team's slug"
    problems("rules:\n  - {name: a, require: {team: x}}\n  - {name: a, require: {team: y}}\n").join.should contain "two rules are named “a”"
    problems("rules:\n  - name: a\n    when: {paths: ['']}\n    require: {team: x}\n").join.should contain "path pattern"
    problems("just text").join.should contain "list of rules"
    problems("rules: [\n").join.should contain "not valid YAML"
    problems("x" * 40_000).join.should contain "larger than"
    problems(Vintage::Policy::Document::TOO_LARGE).join.should contain "larger than"
  end

  it "reports every problem at once" do
    found = problems("rules:\n  - name: a\n    when: {tags: [nope]}\n    require: {team: x, approvals: 99}\n")
    found.size.should eq 2
  end
end

describe Vintage::Policy::Glob do
  it "matches the way people write path rules" do
    glob = ->(pattern : String, path : String) { Vintage::Policy::Glob.regex(pattern).matches?(path) }
    glob.call("**/auth/**", "src/auth/token.rs").should be_true
    glob.call("**/auth/**", "auth/token.rs").should be_true
    glob.call("**/auth/**", "src/author/token.rs").should be_false
    glob.call("db/migrations/**", "db/migrations/2026/a.sql").should be_true
    glob.call("db/migrations/**", "app/db/migrations/a.sql").should be_false
    glob.call("config/iam_*", "config/iam_keys.toml").should be_true
    glob.call("config/iam_*", "config/iam/keys.toml").should be_false
    glob.call("*.sql", "db/a.sql").should be_true
    glob.call("*.sql", "db/a.sql.bak").should be_false
    glob.call("src/?.rs", "src/a.rs").should be_true
    glob.call("src/a.rs", "src/aXrs").should be_false
    glob.call("/README.md", "README.md").should be_true
  end
end

describe "Vintage::Policy::Document reverts" do
  it "reads the reverts setting, opt-in, and refuses what it does not know" do
    Vintage::Policy::Document.parse("rules: []\n").revert_approvals.should be_nil
    Vintage::Policy::Document.parse("reverts: {approvals: 0}\n").revert_approvals.should eq 0
    Vintage::Policy::Document.parse("reverts: {approvals: 2}\n", repository: true).revert_approvals.should eq 2

    problems("reverts: {approvals: 11}\n").join.should contain "from 0 to 10"
    problems("reverts: {approvals: -1}\n").join.should contain "from 0 to 10"
    problems("reverts: {approval: 0}\n").join.should contain "“approval”"
    problems("reverts: {}\n").join.should contain "needs “approvals”"
    problems("reverts: 0\n").join.should contain "must be a mapping"
  end
end

describe "Vintage::Policy::Document agent_review" do
  it "lets only the organization, and only a rule without a team, count reviewer agents" do
    rule = Vintage::Policy::Document.parse("rules:\n  - name: pair\n    require: {approvals: 2, agent_review: 1}\n").rules.first
    rule.agent_review.should eq 1
    Vintage::Policy::Document.parse("rules:\n  - name: pair\n    require: {approvals: 2}\n").rules.first.agent_review.should eq 0

    expect_raises(Vintage::Policy::Invalid, /cannot let agents approve/) do
      Vintage::Policy::Document.parse("rules:\n  - name: pair\n    require: {approvals: 2, agent_review: 1}\n", repository: true)
    end
  end

  it "refuses agent_review with a team, beyond the rule's count, or that is not a number" do
    problems("rules:\n  - name: sec\n    require: {team: sec-team, agent_review: 1}\n").join.should contain "a team's approvals come from people"
    problems("rules:\n  - name: pair\n    require: {approvals: 1, agent_review: 2}\n").join.should contain "from 1 to 1"
    problems("rules:\n  - name: pair\n    require: {approvals: 2, agent_review: yes}\n").join.should contain "“agent_review”"
  end
end

describe "Vintage::Policy::Document beyond_intent" do
  it "reads beyond_intent from either policy, as a condition" do
    text = "rules:\n  - name: says-less\n    when: {beyond_intent: true}\n    require: {approvals: 2}\n"
    rule = Vintage::Policy::Document.parse(text, repository: true).rules.first
    rule.beyond_intent.should be_true
    rule.unconditional?.should be_false
    Vintage::Policy::Describe.when(rule).should eq "A change that goes beyond what its review says"
    with_paths = Vintage::Policy::Document.parse("rules:\n  - name: s\n    when: {paths: [\"src/**\"], beyond_intent: true}\n    require: {approvals: 2}\n").rules.first
    Vintage::Policy::Describe.when(with_paths).should eq "Any file matching src/**, and where it goes beyond what its review says"
  end

  it "refuses a beyond_intent that is not true or false" do
    problems("rules:\n  - name: s\n    when: {beyond_intent: maybe}\n    require: {approvals: 2}\n").join.should contain "“beyond_intent”"
  end

  it "reads visibility from the organization's policy only, strictly" do
    text = "visibility:\n  - paths: [\"infra/secrets/**\", \"billing/**\"]\n    teams: [\"@security\"]\n    repositories: [platform]\n"
    hidden = Vintage::Policy::Document.parse(text).visibility
    hidden.size.should eq 1
    hidden.first.paths.should eq ["infra/secrets/**", "billing/**"]
    hidden.first.teams.should eq ["security"]
    hidden.first.repositories.should eq ["platform"]
    Vintage::Policy::Document.parse("default:\n  approvals: 1\n").visibility.should be_empty

    expect_raises(Vintage::Policy::Invalid, /only for the organization's policy/) { Vintage::Policy::Document.parse(text, repository: true) }
    expect_raises(Vintage::Policy::Invalid, /needs “teams”/) { Vintage::Policy::Document.parse("visibility:\n  - paths: [\"a/**\"]\n") }
    expect_raises(Vintage::Policy::Invalid, /needs “paths”/) { Vintage::Policy::Document.parse("visibility:\n  - teams: [security]\n") }
    expect_raises(Vintage::Policy::Invalid, /does not know: “team”/) { Vintage::Policy::Document.parse("visibility:\n  - paths: [\"a/**\"]\n    team: security\n") }
    expect_raises(Vintage::Policy::Invalid, /must be a list/) { Vintage::Policy::Document.parse("visibility: all\n") }
  end

  it "reads sole_maintainer from the organization's policy only, as true or false" do
    Vintage::Policy::Document.parse("sole_maintainer: true\n").sole_maintainer?.should be_true
    Vintage::Policy::Document.parse("sole_maintainer: false\n").sole_maintainer?.should be_false
    Vintage::Policy::Document.parse("default:\n  approvals: 1\n").sole_maintainer?.should be_false

    expect_raises(Vintage::Policy::Invalid, /only for the organization's policy/) { Vintage::Policy::Document.parse("sole_maintainer: true\n", repository: true) }
    expect_raises(Vintage::Policy::Invalid, /must be true or false/) { Vintage::Policy::Document.parse("sole_maintainer: yes please\n") }
  end
end
