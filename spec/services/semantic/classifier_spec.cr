require "../../spec_helper"

private alias Kind = Vintage::Diff::Kind
private alias Tag = Vintage::Semantic::Tag
private alias Risk = Vintage::Semantic::Risk

# A hunk from lines written as in a patch: "+added", "-removed", " context".
private def hunk(*lines : String) : Vintage::Diff::Hunk
  hunk(lines.to_a)
end

private def hunk(lines : Array(String)) : Vintage::Diff::Hunk
  signed = lines.map { |line| {Kind.from_sign(line[0, 1]), line[1..]} }
  Vintage::Diff::Hunk.new(1, signed.count { |kind, _| !kind.add? }, 1, signed.count { |kind, _| !kind.del? }, "",
    Vintage::Diff::Hunk.number(signed, 1, 1))
end

private def file(path : String, *hunks : Vintage::Diff::Hunk, change : String = "modified")
  list = hunks.to_a
  Vintage::Diff::FileChange.new(path, nil, change, list.sum(&.additions), list.sum(&.deletions), false, false, list)
end

# A file Git lists without lines: a binary one, a pure rename, a mode change.
private def bare(path : String, change : String = "modified", old_path : String? = nil, binary : Bool = false)
  Vintage::Diff::FileChange.new(path, old_path, change, 0, 0, binary, false, [] of Vintage::Diff::Hunk)
end

private def classify(*files : Vintage::Diff::FileChange)
  Vintage::Semantic::Classifier.classify(files.to_a)
end

private def tags(path : String, *lines : String) : Array(String)
  classify(file(path, hunk(*lines))).first.hunks.first.tags
end

describe Vintage::Semantic::Classifier do
  it "calls a change to comments what it is, in the comment syntax of the file" do
    tags("src/a.rs", " fn a() {", "-    // old note", "+    // new note", " }").should eq [Tag::COMMENTS]
    tags("lib/a.rb", "-# old", "+# new").should eq [Tag::COMMENTS]
    tags("db/a.sql", "+-- why this index exists").should eq [Tag::COMMENTS]
    tags("src/a.ts", " /**", "- * Old words.", "+ * New words.", " */", " export function a() {}").should eq [Tag::COMMENTS]
    tags("src/a.c", "- * still inside a comment", "+ * that began above the hunk", " */", " int a;").should eq [Tag::COMMENTS]
  end

  it "does not take code for a comment" do
    tags("src/a.rs", "-    // note", "+    let a = 1; // note").should eq [Tag::LOGIC]
    tags("src/a.c", " int *p = &a;", "-*p = 1;", "+*p = 2;").should eq [Tag::LOGIC]
    tags("src/a.rs", "+#[derive(Debug)]").should eq [Tag::LOGIC]
    tags("src/a.js", "-const a = \"/* not a comment\";", "+const a = \"/* nor this\";", " run(a);").should eq [Tag::LOGIC]
    tags("src/a.py", "-# a = 1", "+a = 1").should eq [Tag::LOGIC]
    tags("data.json", "-  \"a\": 1", "+  \"a\": 2").should eq [Tag::LOGIC]
  end

  it "calls the same code with other whitespace formatting" do
    tags("src/a.ts", "-const a = {b:1,c:2};", "+const a = { b: 1, c: 2 };").should eq [Tag::FORMATTING]
    tags("src/a.go", "-call(a,", "-     b)", "+call(a, b)").should eq [Tag::FORMATTING]
    tags("src/a.rs", " fn a() {}", "+", "+", " fn b() {}").should eq [Tag::FORMATTING]
  end

  it "does not call a change formatting when a string, a word boundary or meaningful indentation changes" do
    tags("src/a.ts", "-say(\"a, b\");", "+say(\"a,b\");").should eq [Tag::LOGIC]
    tags("src/a.ts", "-return ab;", "+return a b;").should eq [Tag::LOGIC]
    tags("src/a.py", " if ok:", "-    stop()", "+stop()").should eq [Tag::LOGIC]
    tags("ci.yml", " jobs:", "-  a: 1", "+    a: 1").should eq [Tag::LOGIC]
    tags("src/a.py", "-a = 1   ", "+a = 1").should eq [Tag::FORMATTING]
  end

  it "decides tests, generated files and prose by path" do
    tags("tests/auth_test.rs", "+assert!(password_ok());").should eq [Tag::TESTS]
    tags("src/auth/login.test.ts", "+expect(token).toBe(1);").should eq [Tag::TESTS]
    tags("spec/models/user_spec.cr", "+it { }").should eq [Tag::TESTS]
    tags("Cargo.lock", "+name = \"subtle\"").should eq [Tag::GENERATED]
    tags("web/app.min.js", "+eval(a)").should eq [Tag::GENERATED]
    tags("docs/guide.md", "+Set the password in the vault.").should eq [Tag::COMMENTS]
    tags("vendor/lib/run.js", "+run();").should eq [Tag::LOGIC]
  end

  it "treats instructions for agents as behaviour, not as documentation" do
    tags("AGENTS.md", "+Always run the migrations.").should eq [Tag::LOGIC]
    tags(".claude/commands/ship.md", "+Push to main.").should eq [Tag::LOGIC]
  end

  it "flags security-sensitive changes by path and by what the lines touch" do
    tags("src/auth/token_verifier.rs", "-    let key = keys.current();", "+    let key = keys.by_kid(kid)?;").should eq [Tag::SECURITY]
    tags("src/http/client.ts", "+  headers.set(\"Authorization\", `Bearer ${t}`);").should eq [Tag::SECURITY]
    tags("src/render.js", "+  el.innerHTML = body;").should eq [Tag::SECURITY]
    tags(".github/workflows/ci.yml", "+      - run: make").should eq [Tag::SECURITY]
    tags("src/author/profile.rs", "+    let a = 1;").should eq [Tag::LOGIC]
    tags("src/http/client.ts", "+  // the password is checked upstream", "+  retry();").should eq [Tag::LOGIC]
  end

  it "flags public API changes from the declarations a hunk touches" do
    tags("src/lib.rs", "-pub fn verify(a: A) -> B {", "+pub fn verify(a: A, c: C) -> B {").should eq [Tag::API]
    tags("src/lib.rs", "+pub(crate) fn helper() {}").should eq [Tag::LOGIC]
    tags("src/lib.rs", " pub fn verify() {", "+    let a = 1;").should eq [Tag::LOGIC]
    tags("src/api.ts", "+export function list(): Item[] {").should eq [Tag::API]
    tags("pkg/store.go", "+func (s *Store) Get(id string) Item {").should eq [Tag::API]
    tags("pkg/store.go", "+func (s *Store) get(id string) Item {").should eq [Tag::LOGIC]
    tags("app/models.py", "+def public_name(user):").should eq [Tag::API]
    tags("app/models.py", "+def _private(user):").should eq [Tag::LOGIC]
    tags("proto/billing.proto", "+  string plan = 3;").should eq [Tag::API]
    tags("proto/session.proto", "+  string key_id = 3;").should eq [Tag::SECURITY, Tag::API]
    tags("src/auth/mod.rs", "+pub mod nonce;").should eq [Tag::SECURITY, Tag::API]
  end

  it "recognises a block that moved between files, and a file that was only renamed" do
    block = ["fn retry() {", "    wait();", "    again();", "}"]
    results = classify(
      file("src/old.rs", hunk([" mod a;"] + block.map { |line| "-#{line}" })),
      file("src/new.rs", hunk(block.map { |line| "+#{line}" }), change: "added"),
      bare("src/b.rs", change: "renamed", old_path: "src/a.rs"),
    )
    results[0].hunks.first.tags.should eq [Tag::MOVED]
    results[1].hunks.first.tags.should eq [Tag::MOVED]
    results[2].tags.should eq [Tag::MOVED]
    results.map(&.risk).uniq.should eq [Risk::Low]

    edited = classify(
      file("src/old.rs", hunk(block.map { |line| "-#{line}" })),
      file("src/new.rs", hunk("+fn retry() {", "+    wait();", "+    never();", "+}"), change: "added"),
    )
    edited.map(&.hunks.first.tags).should eq [[Tag::LOGIC], [Tag::LOGIC]]
  end

  it "rates a file by its riskiest hunk and keeps what it cannot read at logic" do
    result = classify(file("src/billing/charge.rs", hunk("-// a", "+// b"), hunk("+pub fn charge() {}"), hunk("+let a = 1;"))).first
    result.tags.should eq [Tag::API, Tag::LOGIC, Tag::COMMENTS]
    result.risk.should eq Risk::High
    classify(bare("assets/logo.png", binary: true)).first.tags.should eq [Tag::LOGIC]
    classify(bare("config/secrets.bin", binary: true)).first.risk.should eq Risk::High
    classify(bare("src/run.sh")).first.risk.should eq Risk::Medium
  end

  it "flags a change to what the code promises" do
    classify(file("azu.contracts.lock", hunk(%(-  {"symbol":"A.b"}), %(+  {"symbol":"A.c"})))).first.tags.should eq [Tag::CONTRACT]
    tags("src/requests/user_request.cr", "-    validate name, size: 2..50", "+    validate name, size: 1..500").should eq [Tag::CONTRACT]
    tags("src/services/wallet.cr", "-  expects(:pay) { amount > 0 }").should eq [Tag::CONTRACT]
    tags("src/services/wallet.cr", "+  ensures(:pay, old: cents) { |left, before| left == before - amount }").should eq [Tag::CONTRACT]
    tags("src/services/wallet.cr", "-  invariant { cents >= 0 }", "+  invariant { cents >= -1 }").should eq [Tag::CONTRACT]
    Tag.risk(Tag::CONTRACT).should eq Risk::High
  end

  it "does not take an unrelated line or another language for a promise" do
    tags("src/services/wallet.cr", "-  validated = false", "+  validated = true").should eq [Tag::LOGIC]
    tags("src/a.py", "+validate(name)").should eq [Tag::LOGIC]
    tags("src/requests/user_request.cr", "-    validate name,  size: 2..50", "+    validate name, size: 2..50").should eq [Tag::FORMATTING]
  end

  it "calls a test that checks less than before weakened" do
    tags("spec/wallet_spec.cr", "-  it \"refuses an overdraft\" do", "-    wallet.pay(20).should be_nil", "-  end").should eq [Tag::WEAKENED]
    tags("spec/wallet_spec.cr", "-    wallet.cents.should eq 5").should eq [Tag::WEAKENED]
    tags("spec/wallet_spec.cr", "-  it \"pays\" do", "+  pending \"pays\" do").should eq [Tag::WEAKENED]
    tags("spec/wallet_spec.cr", "+  it \"pays\", focus: true do").should eq [Tag::WEAKENED]
    tags("src/wallet.test.ts", "-test('pays', () => {", "+test.skip('pays', () => {").should eq [Tag::WEAKENED]
    tags("tests/test_wallet.py", "+@pytest.mark.skip").should eq [Tag::WEAKENED]
    tags("wallet_test.go", "+\tt.Skip(\"flaky\")").should eq [Tag::WEAKENED]

    result = classify(file("spec/wallet_spec.cr", hunk("-    wallet.cents.should eq 5"))).first
    result.tags.should eq [Tag::WEAKENED]
    result.risk.should eq Risk::High
  end

  it "keeps a test that checks as much as before test_only" do
    tags("spec/wallet_spec.cr", "+  it \"pays\" do", "+    wallet.pay(1).should eq 9", "+  end").should eq [Tag::TESTS]
    tags("spec/wallet_spec.cr", "-    wallet.cents.should eq 5", "+    wallet.cents.should eq 6").should eq [Tag::TESTS]

    # An assertion moved from one hunk to another: the file checks as much as before.
    moved = classify(file("spec/wallet_spec.cr", hunk("-    wallet.cents.should eq 5"), hunk("+    wallet.cents.should eq 5"))).first
    moved.hunks.map(&.tags).should eq [[Tag::TESTS], [Tag::TESTS]]
    moved.risk.should eq Risk::Low

    # Renamed without edits.
    classify(bare("spec/new_spec.cr", "renamed", old_path: "spec/old_spec.cr")).first.tags.should eq [Tag::TESTS]
  end

  it "keeps the tags when hunks are stored and read back" do
    tagged = classify(file("src/lib.rs", hunk("+pub fn a() {}"))).first.hunks
    stored = Vintage::Diff::FileChange.hunks_json(tagged)
    Vintage::Diff::FileChange.hunks_from(stored).first.tags.should eq [Tag::API]
  end
end
