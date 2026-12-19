require "../../spec_helper"

describe Vintage::Reviews::Claims do
  it "reads one claim per line and the code each one points at" do
    claims = Vintage::Reviews::Claims.parse(<<-TEXT)
      Signatures are compared in constant time src/auth/verify.rs:38

      - Unknown key ids are rejected @ verify.rs:12
      * No caller relies on the current key
      The ratio is 3:1 and stays
      TEXT

    claims.map(&.body).should eq [
      "Signatures are compared in constant time", "Unknown key ids are rejected",
      "No caller relies on the current key", "The ratio is 3:1 and stays",
    ]
    claims.map(&.path).should eq ["src/auth/verify.rs", "verify.rs", nil, nil]
    claims.map(&.line).should eq [38, 12, nil, nil]
  end

  it "keeps a bounded number of claims of bounded length" do
    claims = Vintage::Reviews::Claims.parse((1..40).map { |n| "claim #{n} #{"x" * 500}" }.join("\n"))
    claims.size.should eq Vintage::Reviews::Claims::MAX
    claims.all? { |claim| claim.body.size <= Vintage::Reviews::Claims::BODY_MAX }.should be_true
  end
end
