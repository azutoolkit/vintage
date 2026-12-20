require "../../spec_helper"

private LOGIC    = Vintage::Semantic::Tag::LOGIC
private SECURITY = Vintage::Semantic::Tag::SECURITY
private API      = Vintage::Semantic::Tag::API

private def finding(path : String, tag : String) : Vintage::Intent::Finding
  Vintage::Intent::Finding.new(path, tag, "The review says it fixes a typo, but #{path} changes something.")
end

private def claim(position : Int32, path : String?, line : Int32?) : Claim
  Claim.new(1_i64, position, "Something is affected", path, line)
end

describe Vintage::Reviews::Posture do
  it "asks for nothing when the change is what it says and no claim points outside the diff" do
    Vintage::Reviews::Posture.checks([] of Vintage::Intent::Finding, [] of Claim).should be_empty
    Vintage::Reviews::Posture.level(Vintage::Semantic::Risk::High, 0).should eq ""
    Vintage::Reviews::Posture.summary(0, 0).should eq ""
  end

  it "lists one check per finding, one per claim outside the diff, and the mismatch itself last" do
    checks = Vintage::Reviews::Posture.checks(
      [finding("src/app.rb", LOGIC), finding("src/auth/login.rb", SECURITY), finding("src/api.rb", API)],
      [claim(2, "src/app.rb", 12), claim(4, "lib/report.rb", nil)])

    checks.map(&.kind).should eq ["finding", "finding", "finding", "outside", "outside", "mismatch"]
    checks.map(&.sentence).should eq [
      "Confirm that the logic change in src/app.rb is intended.",
      "Confirm that the security-sensitive change in src/auth/login.rb is intended.",
      "Confirm that the public API change in src/api.rb is intended.",
      "Check app.rb:12: the author points at it, and it is not part of the diff.",
      "Check report.rb: the author points at it, and it is not part of the diff.",
      "Resolve the mismatch between the description and the diff, or approve knowing it.",
    ]
    checks[3].position.should eq 2
    checks[3].line.should eq 12
    checks.last.path.should be_nil
  end

  it "has no mismatch to resolve when claims only point outside the diff" do
    checks = Vintage::Reviews::Posture.checks([] of Vintage::Intent::Finding, [claim(0, "src/app.rb", 12)])
    checks.map(&.kind).should eq ["outside"]
    Vintage::Reviews::Posture.level(Vintage::Semantic::Risk::Medium, 0).should eq ""
    Vintage::Reviews::Posture.summary(0, 1).should eq "1 line outside the diff"
  end

  it "says how much caution a mismatch asks for, by the revision's risk" do
    Vintage::Reviews::Posture.level(Vintage::Semantic::Risk::Medium, 1).should eq "Elevated caution"
    Vintage::Reviews::Posture.level(Vintage::Semantic::Risk::High, 2).should eq "High caution"
    Vintage::Reviews::Posture.summary(1, 2).should eq "The description and the diff disagree · 2 lines outside the diff"
  end
end
