require "../../spec_helper"

# A change of one line, or of a file whose lines are not known.
private def change(text : String, path : String = "src/app.rb", binary : Bool = false) : Vintage::Diff::FileChange
  hunks = binary ? [] of Vintage::Diff::Hunk : [Vintage::Diff::Hunk.new(1, 1, 1, 1, "", [
    Vintage::Diff::Line.new(Vintage::Diff::Kind::Del, "old", 1, nil),
    Vintage::Diff::Line.new(Vintage::Diff::Kind::Add, text, nil, 1),
  ])]
  Vintage::Diff::FileChange.new(path, nil, "modified", 1, 1, binary, false, hunks)
end

private def revision(sha : String) : Revision
  Revision.new(1_i64, 1, sha, "ana").tap { |made| made.head_sha = sha }
end

describe Vintage::Reviews::Viewed do
  it "is the same for the same change in another revision, and differs when the change or the path does" do
    first, second = revision("a" * 40), revision("b" * 40)
    digest = Vintage::Reviews::Viewed.digest(change("new"), first)

    Vintage::Reviews::Viewed.digest(change("new"), second).should eq digest
    Vintage::Reviews::Viewed.digest(change("newer"), first).should_not eq digest
    Vintage::Reviews::Viewed.digest(change("new", "src/other.rb"), first).should_not eq digest
  end

  it "holds for one revision only where the lines are not known" do
    first, second = revision("a" * 40), revision("b" * 40)
    picture = change("", "logo.png", binary: true)
    Vintage::Reviews::Viewed.digest(picture, first).should_not eq Vintage::Reviews::Viewed.digest(picture, second)
  end
end
