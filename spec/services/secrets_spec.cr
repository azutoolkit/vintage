require "../spec_helper"

describe Vintage::Secrets do
  it "opens what it sealed, and seals the same text differently each time" do
    first = Vintage::Secrets.seal("-----BEGIN RSA PRIVATE KEY-----\nabc", "github.private_key")
    second = Vintage::Secrets.seal("-----BEGIN RSA PRIVATE KEY-----\nabc", "github.private_key")
    first.should_not eq second
    first.should_not contain "PRIVATE KEY"
    Vintage::Secrets.open(first, "github.private_key").should eq "-----BEGIN RSA PRIVATE KEY-----\nabc"
  end

  it "refuses a value sealed for another binding" do
    sealed = Vintage::Secrets.seal("s3cret", "github.client_secret")
    expect_raises(Vintage::Secrets::Error) { Vintage::Secrets.open(sealed, "github.webhook_secret") }
  end

  it "refuses an altered value" do
    version, iv, body, tag = Vintage::Secrets.seal("s3cret", "x").split('.')
    flipped = body[0] == 'A' ? "B#{body[1..]}" : "A#{body[1..]}"
    expect_raises(Vintage::Secrets::Error) { Vintage::Secrets.open({version, iv, flipped, tag}.join('.'), "x") }
    expect_raises(Vintage::Secrets::Error) { Vintage::Secrets.open("plain text", "x") }
  end

  it "handles the empty string and non-ASCII text" do
    Vintage::Secrets.open(Vintage::Secrets.seal("", "e"), "e").should eq ""
    Vintage::Secrets.open(Vintage::Secrets.seal("clé ✓", "e"), "e").should eq "clé ✓"
  end
end
