require "../../spec_helper"

private def line(kind : Vintage::Diff::Kind, text : String, old_no : Int32?, new_no : Int32?) : Vintage::Diff::Line
  Vintage::Diff::Line.new(kind, text, old_no, new_no)
end

# One unchanged line, two removed lines replaced by three, one unchanged line.
private def hunk : Vintage::Diff::Hunk
  Vintage::Diff::Hunk.new(1, 4, 1, 5, "", [
    line(Vintage::Diff::Kind::Context, "top", 1, 1),
    line(Vintage::Diff::Kind::Del, "old a", 2, nil),
    line(Vintage::Diff::Kind::Del, "old b", 3, nil),
    line(Vintage::Diff::Kind::Add, "new a", nil, 2),
    line(Vintage::Diff::Kind::Add, "new b", nil, 3),
    line(Vintage::Diff::Kind::Add, "new <c>", nil, 4),
    line(Vintage::Diff::Kind::Context, "end", 4, 5),
  ])
end

describe Vintage::Reviews::DiffHtml do
  it "draws the unified view exactly as before when nothing else is asked" do
    html = Vintage::Reviews::DiffHtml.hunks([hunk], "f1")

    html.should eq %(<div class="hunk-head"><span class="mono range">Lines 1–5</span></div><div class="diff">) +
                   %(<div class="diff-line" id="f1-R1"><span class="n">1</span><span class="n">1</span><span class="s"></span><span class="t">top</span></div>) +
                   %(<div class="diff-line del" id="f1-L2"><span class="n">2</span><span class="n"></span><span class="s">-</span><span class="t">old a</span></div>) +
                   %(<div class="diff-line del" id="f1-L3"><span class="n">3</span><span class="n"></span><span class="s">-</span><span class="t">old b</span></div>) +
                   %(<div class="diff-line add" id="f1-R2"><span class="n"></span><span class="n">2</span><span class="s">+</span><span class="t">new a</span></div>) +
                   %(<div class="diff-line add" id="f1-R3"><span class="n"></span><span class="n">3</span><span class="s">+</span><span class="t">new b</span></div>) +
                   %(<div class="diff-line add" id="f1-R4"><span class="n"></span><span class="n">4</span><span class="s">+</span><span class="t">new &lt;c&gt;</span></div>) +
                   %(<div class="diff-line" id="f1-R5"><span class="n">4</span><span class="n">5</span><span class="s"></span><span class="t">end</span></div></div>)
  end

  it "sets removed lines beside the added ones, row by row, and leaves the shorter side empty" do
    html = Vintage::Reviews::DiffHtml.hunks([hunk], "f1", split: true)

    html.should contain %(<div class="diff sides">)
    html.scan(%(<div class="diff-row">)).size.should eq 5
    # An unchanged line fills both halves; its id stays on the new half.
    html.should contain %(<div class="diff-row"><div class="diff-line"><span class="n">1</span><span class="s"></span><span class="t">top</span></div>) +
                        %(<div class="diff-line" id="f1-R1"><span class="n">1</span><span class="s"></span><span class="t">top</span></div></div>)
    html.should contain %(<div class="diff-row"><div class="diff-line del" id="f1-L2"><span class="n">2</span><span class="s">-</span><span class="t">old a</span></div>) +
                        %(<div class="diff-line add" id="f1-R2"><span class="n">2</span><span class="s">+</span><span class="t">new a</span></div></div>)
    html.should contain %(id="f1-L3")
    # The third added line has nothing beside it.
    html.should contain %(<div class="diff-row"><div class="diff-line none"></div>) +
                        %(<div class="diff-line add" id="f1-R4"><span class="n">4</span><span class="s">+</span><span class="t">new &lt;c&gt;</span></div></div>)
    html.should contain %(<div class="diff-line" id="f1-R5"><span class="n">5</span>)
    # Every line has one id, as in the unified view.
    html.scan(/ id="f1-[LR]\d+"/).size.should eq 7
  end

  it "marks the changed part inside a line in the split view too" do
    hunk = Vintage::Diff::Hunk.new(1, 1, 1, 1, "", [
      line(Vintage::Diff::Kind::Del, "total = 1", 1, nil),
      line(Vintage::Diff::Kind::Add, "total = 2", nil, 1),
    ])

    html = Vintage::Reviews::DiffHtml.hunks([hunk], "f1", split: true)

    html.should contain %(total = <span class="x">1</span>)
    html.should contain %(total = <span class="x">2</span>)
  end

  it "names who last changed each old line, once per run of one commit, and nothing beside an added line" do
    first = Vintage::Reviews::Blame::Line.new("a" * 40, "Dana <b>", Time.utc - 2.hours, "Start \"here\"")
    landed = Vintage::Reviews::Blame::Line.new("b" * 40, "priya", Time.utc - 3.days, "Rename", "V-7", "/acme/reviews/7")
    blame = {1 => first, 2 => first, 3 => landed, 4 => landed}

    [false, true].each do |split|
      html = Vintage::Reviews::DiffHtml.hunks([hunk], "f1", split: split, blame: blame)

      html.should contain %(<span class="b" title="Start &quot;here&quot;"><span class="mono">aaaaaaa</span><span class="who">Dana &lt;b&gt;</span><span class="faint">2h</span></span>)
      html.should contain %(<a class="mono" href="/acme/reviews/7">V-7</a><span class="who">priya</span>)
      html.scan("aaaaaaa").size.should eq 1
      html.scan("V-7").size.should eq 1
      html.scan(%(<span class="b same"></span>)).size.should eq 2
      html.should contain %(<div class="diff-line add" id="f1-R2">) + (split ? "" : %(<span class="b"></span>)) + %(<span class="n">)
    end
  end

  it "says a claim above the line of the new file it names, once, escaped, in both views" do
    [false, true].each do |split|
      html = Vintage::Reviews::DiffHtml.hunks([hunk], "f1", split: split, claims: {3 => ["b <is> new"], 5 => ["the end stays"], 40 => ["elsewhere"]})

      html.scan(%(class="claim-note")).size.should eq 2
      html.should contain "<span>b &lt;is&gt; new</span>"
      html.should_not contain "elsewhere"
      (html.index!(%(id="f1-R2")) < html.index!("b &lt;is&gt; new") < html.index!(%(id="f1-R3"))).should be_true
      (html.index!(%(id="f1-R4")) < html.index!("the end stays") < html.index!(%(id="f1-R5"))).should be_true
    end
  end
end
