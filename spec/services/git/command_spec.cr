require "../../spec_helper"

private def said(line : String) : String
  "remote: something first\nTo https://github.com/acme/platform.git\n ! [remote rejected] 0123456 -> vintage/landing/7 (#{line})\n" \
  "error: failed to push some refs to 'https://github.com/acme/platform.git'"
end

describe Vintage::Git::Command do
  # Made up, and put together here so that no scanner takes them for real ones.
  token = "ghs_#{"a1B2" * 9}"
  encoded = Base64.strict_encode("x-access-token:#{token}")

  it "keeps what Git said, without the credentials it was given" do
    env = {"GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "http.https://github.com/.extraheader",
           "GIT_CONFIG_VALUE_0" => "Authorization: Basic #{encoded}"}
    script = %(!echo "sent $GIT_CONFIG_VALUE_0 bare #{encoded}, plain #{token}" >&2; exit 3)
    error = expect_raises(Vintage::Git::Error) { Vintage::Git::Command.run(["-c", "alias.leak=#{script}", "leak"], env: env) }

    error.detail.should contain "sent Authorization: Basic [redacted] bare [redacted], plain [redacted]"
    error.logged.should start_with "Git could not do this: sent"
    [error.detail, error.logged].each do |text|
      text.should_not contain token
      text.should_not contain encoded
    end
  end

  it "takes out credentials it was not told of, by their shape" do
    {"fatal: unable to access 'https://x-access-token:#{token}@github.com/a/b.git/'",
     "authorization: bearer #{token}", "Authorization: #{encoded}", "token github_pat_#{"9z" * 20} expired",
     "ghs_123456_eyJh.eyJp-x.c2ln_x"}.each do |line|
      text = Vintage::Git::Command.detail(line)
      text.should contain "[redacted]"
      [token, encoded, "9z9z", "eyJ"].each { |secret| text.should_not contain secret }
    end
    plain = "fatal: unable to access 'https://github.com/a/b.git/': Could not resolve host: github.com"
    Vintage::Git::Command.detail(plain).should eq plain
  end

  it "keeps the end of a long answer, and no part of a credential the cut runs through" do
    text = Vintage::Git::Command.detail("#{"x" * 50}#{encoded}#{"y" * 1990}\nthe end", {"H" => "Authorization: Basic #{encoded}"})
    text.size.should eq Vintage::Git::Command::DETAIL_LIMIT
    text.should end_with "the end"
    text.should_not contain encoded[-6..]
  end

  it "always has Git's words when Git fails" do
    30.times do
      expect_raises(Vintage::Git::Error) { Vintage::Git::Command.run(["no-such-command"]) }.detail.should contain "no-such-command"
    end
  end

  it "holds Git to its limits, also in a command that carries a credential, and starts no repack of its own" do
    env = {"GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "http.https://github.com/.extraheader",
           "GIT_CONFIG_VALUE_0" => "Authorization: Basic #{encoded}"}
    settings = Vintage::Git::Command.run(["config", "--list"], env: env).lines
    %w[gc.auto=0 maintenance.auto=false pack.threads=1 pack.windowmemory=16m pack.deltacachesize=16m
      core.deltabasecachelimit=16m].each { |setting| settings.should contain setting }
    settings.should contain "http.https://github.com/.extraheader=Authorization: Basic #{encoded}"
  end

  it "logs an answer of several lines as one" do
    Vintage::Git::Error.new("No", "one\n  two\e[31m\r\nthree").logged.should eq "No: one two [31m three"
    Vintage::Git::Error.new("No").logged.should eq "No"
  end
end

describe Vintage::Git::Refused do
  it "is what the other side decided about the commit" do
    ["refusing to allow a GitHub App to create or update workflow `.github/workflows/ci.yml` without `workflows` permission",
    # The words of a passing trouble in a file's name do not make it one.
     "refusing to allow a GitHub App to create or update workflow `.github/workflows/internal-timeout.yml` without `workflows` permission",
     "push declined due to repository rule violations", "pre-receive hook declined", "protected branch hook declined"].each do |reason|
      Vintage::Git::Refused.reason(said(reason)).should eq reason
    end
  end

  it "is not a lost connection, a host in trouble or a missing login" do
    ["Internal Server Error", "unpacker error", "failed to update ref", "cannot lock ref 'refs/heads/x'"].each do |trouble|
      Vintage::Git::Refused.reason(said(trouble)).should be_nil
    end
    ["fatal: unable to access 'https://github.com/a/b.git/': Could not resolve host: github.com",
     "error: RPC failed; HTTP 502 curl 22\nfatal: the remote end hung up unexpectedly",
     "remote: Permission to a/b.git denied to vintage[bot].\nfatal: unable to access 'https://github.com/a/b.git/': The requested URL returned error: 403",
     ""].each { |words| Vintage::Git::Refused.reason(words).should be_nil }
  end
end
