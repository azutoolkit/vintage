require "../../spec_helper"

# The pieces of `line` as "kind:text", plain pieces without a kind.
private def pieces(path : String, line : String) : Array(String)
  language = Vintage::Reviews::Syntax.language(path).not_nil!
  found = [] of String
  Vintage::Reviews::Syntax.scan(line.to_slice, language) do |start, stop, kind|
    text = String.new(line.to_slice[start, stop - start])
    found << (kind.css ? "#{kind.css}:#{text}" : text)
  end
  found
end

private def marked(old : String, new : String) : {String, String}?
  ranges = Vintage::Reviews::Inline.between(old.to_slice, new.to_slice) || return nil
  {String.new(old.to_slice[ranges[0]]), String.new(new.to_slice[ranges[1]])}
end

describe Vintage::Reviews::Syntax do
  it "knows a language by extension or file name, and leaves prose alone" do
    Vintage::Reviews::Syntax.language("src/auth/token_verifier.rs").should be Vintage::Reviews::Syntax::RUST
    Vintage::Reviews::Syntax.language("Dockerfile").should be Vintage::Reviews::Syntax::DOCKER
    Vintage::Reviews::Syntax.language("docs/guide.md").should be_nil
    Vintage::Reviews::Syntax.language("LICENSE").should be_nil
  end

  it "marks keywords, strings, numbers and comments, and covers the whole line" do
    pieces("a.rs", %(    let key = keys.by_kid("k1", 30); // lookup)).should eq(
      ["    ", "hk:let", " key = keys.by_kid(", %(hs:"k1"), ", ", "hn:30", "); ", "hc:// lookup"])
    pieces("a.ts", "const url = `https://example.test` + 'x';").should eq(
      ["hk:const", " url = ", "hs:`https://example.test`", " + ", "hs:'x'", ";"])
  end

  it "does not take a word inside a longer name for a keyword or a number" do
    pieces("a.rs", "let letter = format2;").should eq ["hk:let", " letter = format2;"]
  end

  it "tells a Rust lifetime from a character" do
    pieces("a.rs", "fn f<'a>(c: char) -> bool { c == 'x' || c == '\\n' }").should eq(
      ["hk:fn", " f<'a>(c: char) -> bool { c == ", "hs:'x'", " || c == ", "hs:'\\n'", " }"])
  end

  it "leaves an apostrophe that opens nothing alone" do
    pieces("a.yml", "description: don't retry").should eq ["hk:description", ": don't retry"]
    pieces("a.py", "x = \"it's\" # isn't").should eq ["x = ", %(hs:"it's"), " ", "hc:# isn't"]
  end

  it "takes # for a comment only at the start of a line or after a blank" do
    pieces("a.sh", %(echo "$#" ${#name} # count)).should eq ["echo ", %(hs:"$#"), " ${#name} ", "hc:# count"]
    pieces("a.rb", %q(name = "a#{b}c")).should eq ["name = ", %q(hs:"a#{b}c")]
  end

  it "reads block comments, also the middle line of one" do
    pieces("a.go", "x := 1 /* one */ + 2").should eq ["x := ", "hn:1", " ", "hc:/* one */", " + ", "hn:2"]
    pieces("A.java", "   * Verifies a token.").should eq ["hc:   * Verifies a token."]
    pieces("a.rs", "    *count += 1;").should eq ["    *count += ", "hn:1", ";"]
  end

  it "marks the names in YAML and TOML" do
    pieces("values.yaml", "  - timeout: 30s # seconds").should eq ["  - ", "hk:timeout", ": ", "hn:30s", " ", "hc:# seconds"]
    pieces("Cargo.toml", %(subtle = "2.6")).should eq ["hk:subtle", " = ", %(hs:"2.6")]
    pieces("Cargo.toml", "[dependencies]").should eq ["hk:[dependencies]"]
    pieces("a.yml", "url: http://example.test").should eq ["hk:url", ": http://example.test"]
  end

  it "keeps a character of several bytes in one piece" do
    pieces("a.py", "größe = 'ß' # ½").should eq ["größe = ", "hs:'ß'", " ", "hc:# ½"]
  end
end

describe Vintage::Reviews::Inline do
  it "finds the part of a replaced line that differs, by whole words" do
    marked("    let key = keys.current();", "    let key = keys.by_kid(kid)?;").should eq({"current()", "by_kid(kid)?"})
    marked("timeout: 15", "timeout: 30").should eq({"15", "30"})
  end

  it "gives an empty part where text was only added" do
    marked("fn verify(token: &Token) {", "fn verify(token: &Token, seen: &Cache) {").should eq({"", ", seen: &Cache"})
  end

  it "marks nothing when the lines share only their indentation" do
    marked("    return Ok(claims);", "    check(&claims)?").should be_nil
  end

  it "marks nothing when most of both lines differs" do
    marked("        return Ok(token.claims.clone());", "        return Err(AuthError::BadSignature);").should be_nil
  end

  it "never cuts a character of several bytes" do
    marked("name = 'größe'", "name = 'grüße'").should eq({"größe", "grüße"})
  end
end

describe Vintage::Reviews::DiffHtml do
  it "colours the code, marks what changed in a replaced line and escapes everything" do
    lines = [
      Vintage::Diff::Line.new(Vintage::Diff::Kind::Context, "fn check(a: &str) {", 1, 1),
      Vintage::Diff::Line.new(Vintage::Diff::Kind::Del, %(    if a < "<b>" { stop(1) }), 2, nil),
      Vintage::Diff::Line.new(Vintage::Diff::Kind::Add, %(    if a < "<b>" { stop(2) }), nil, 2),
    ]
    hunk = Vintage::Diff::Hunk.new(1, 2, 1, 2, "", lines, [] of String)
    html = Vintage::Reviews::DiffHtml.hunks([hunk], "f0", language: Vintage::Reviews::Syntax::RUST)

    html.should contain %(<span class="t"><span class="hk">fn</span> check(a: &amp;str) {</span>)
    html.should contain %(id="f0-L2")
    html.should contain %(<span class="hk">if</span> a &lt; <span class="hs">&quot;&lt;b&gt;&quot;</span> { stop(<span class="hn x">1</span>) })
    html.should contain %(<span class="hn x">2</span>)
    html.should_not contain "<b>"
  end

  it "shows a file of an unknown kind as it is, still marking the change" do
    lines = [
      Vintage::Diff::Line.new(Vintage::Diff::Kind::Del, "Retry after 15 seconds & stop.", 1, nil),
      Vintage::Diff::Line.new(Vintage::Diff::Kind::Add, "Retry after 30 seconds & stop.", nil, 1),
    ]
    hunk = Vintage::Diff::Hunk.new(1, 1, 1, 1, "", lines, [] of String)
    html = Vintage::Reviews::DiffHtml.hunks([hunk], "f0")

    html.should contain %(<span class="t">Retry after <span class="x">30</span> seconds &amp; stop.</span>)
  end
end
