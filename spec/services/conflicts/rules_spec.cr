require "../../spec_helper"

private def rule(before : String, main : String, change : String, path = "a.rb") : {String, String}?
  Vintage::Conflicts::Rules.for(path, Vintage::Conflicts::Region.new(before, main, change), "main").try { |found| {found.choice, found.reason} }
end

describe Vintage::Conflicts::Rules do
  it "prefers the side that did more than move whitespace" do
    rule("a b\n", "a   b\n", "a c\n").should eq({"change", "main changed only whitespace here"})
    rule("a b\n", "a c\n", "\ta b\n").should eq({"main", "this change changed only whitespace here"})
    rule("x\n", "a b\n", "  a b\n").should eq({"main", "both sides differ only in whitespace"})
  end

  it "leaves whitespace alone where it has a meaning" do
    %w[a.py config/app.yml Makefile lib/GNUmakefile view.haml].each { |path| rule("a b\n", "  a b\n", "a c\n", path).should be_nil }
  end

  it "prefers the side that already holds the other's lines" do
    rule("", "one\ntwo\n", "one\n").should eq({"main", "main already has these lines of this change, and more"})
    rule("x\n", "one\n", "zero\none\n").should eq({"change", "this change already has these lines of main, and more"})
  end

  it "says nothing when both did something of their own" do
    rule("x\n", "one\n", "two\n").should be_nil
    # A side that only took lines away is in every other: that is no reason to put them back.
    rule("a\nb\n", "a\nb\nc\n", "a\n").should be_nil
    rule("a\nb\n", "a\nb2\n", "").should be_nil
    rule("ab\n", "a b\n", "abc\n").should be_nil
  end
end

describe Vintage::Conflicts::Answer do
  region = Vintage::Conflicts::Region.new("x\r\n", "one\r\n", "two\r\n")

  it "puts the file's line ends back and takes a side's own lines for that choice" do
    edited = Vintage::Conflicts::Answer.from(region, "edit", "one\r\nand two").not_nil!
    edited.edit?.should be_true
    edited.lines(region).should eq "one\r\nand two\r\n"
    Vintage::Conflicts::Answer.from(region, "edit", "two").not_nil!.choice.should eq "change"
    Vintage::Conflicts::Answer.from(region, "edit", "one\ntwo\n").not_nil!.choice.should eq "main_first"
    Vintage::Conflicts::Answer.from(region, "edit", "").not_nil!.lines(region).should eq ""
    Vintage::Conflicts::Answer.from(region, "both", "").should be_nil
  end

  it "does not run two lines together at the end of a file" do
    last = Vintage::Conflicts::Region.new("x", "one", "two")
    Vintage::Conflicts::Answer.new("main_first").lines(last).should eq "one\ntwo"
    Vintage::Conflicts::Answer.from(last, "edit", "three").not_nil!.lines(last).should eq "three"
  end
end
