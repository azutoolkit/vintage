require "../../spec_helper"

private def spec_file(*lines : String) : Vintage::Diff::FileChange
  signed = lines.to_a.map { |line| {Vintage::Diff::Kind.from_sign(line[0, 1]), line[1..]} }
  hunk = Vintage::Diff::Hunk.new(1, signed.count { |kind, _| !kind.add? }, 1, signed.count { |kind, _| !kind.del? }, "",
    Vintage::Diff::Hunk.number(signed, 1, 1))
  Vintage::Diff::FileChange.new("spec/wallet_spec.cr", nil, "modified", hunk.additions, hunk.deletions, false, false, [hunk])
end

private def summary(file : Vintage::Diff::FileChange) : Vintage::Revisions::Classify::Summary
  Vintage::Revisions::Classify.summary([file], Vintage::Semantic::Classifier.classify([file]))
end

describe Vintage::Revisions::Classify do
  it "rates a revision that weakens a test high, which keeps it out of a batch approval" do
    file = spec_file(" describe Wallet do", "-  it \"refuses an overdraft\" do", "-    wallet.pay(20).should be_nil", "-  end", " end")
    result = summary(file)
    result.risk.should eq Vintage::Semantic::Risk::High
    result.note.should eq "Tests weakened in wallet_spec.cr"

    revision = Revision.new(1_i64, 1, "main", "agent")
    Vintage::Revisions::Classify.apply(revision, result)
    revision.risk.should eq "high"
    revision.tags.should eq "test_weakened"
    Vintage::Semantic::Risk.from(revision.risk).low?.should be_false
  end

  it "keeps a revision that only adds tests mechanical" do
    result = summary(spec_file("+  it \"pays\" do", "+    wallet.pay(1).should eq 9", "+  end"))
    result.risk.should eq Vintage::Semantic::Risk::Low
    result.note.should eq "Tests only · 1 file"
  end
end
