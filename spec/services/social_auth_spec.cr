require "../spec_helper"

private def profile(uid : String, login : String, email : String? = nil, verified : Bool = false) : Authly::SocialProfile
  Authly::SocialProfile.new(provider: "github", uid: uid, email: email, email_verified: verified,
    name: "#{login.capitalize} Example", nickname: login, avatar_url: "https://avatars.example/#{uid}")
end

describe Vintage::SocialAuth do
  describe ".subject" do
    it "creates a user for a GitHub account seen for the first time" do
      subject = Vintage::SocialAuth.subject(profile("501", "mchen", "mchen@example.test", verified: true))

      user = User.find!(subject.to_i64)
      user.email.should eq "mchen@example.test"
      user.github_id.should eq 501
      user.login.should eq "mchen"
      user.name.should eq "Mchen Example"
      Identity.find_by!(provider_uid: "github:501").user_id.should eq user.id
    end

    it "signs the same GitHub account in as the same user and refreshes the profile" do
      first = Vintage::SocialAuth.subject(profile("501", "mchen", "mchen@example.test", verified: true))
      second = Vintage::SocialAuth.subject(profile("501", "mchen-renamed", "other@example.test", verified: true))

      second.should eq first
      User.count.should eq 1
      User.find!(first.to_i64).login.should eq "mchen-renamed"
      User.find!(first.to_i64).email.should eq "mchen@example.test"
    end

    it "never joins an existing account by email" do
      local = Fixtures.local_user("mchen@example.test")

      subject = Vintage::SocialAuth.subject(profile("501", "mchen", "mchen@example.test", verified: true))

      subject.should_not eq local.id.to_s
      User.find!(subject.to_i64).email.should eq "501+mchen@users.noreply.github.com"
      User.find!(local.id.not_nil!).github_id.should be_nil
    end

    it "does not trust an unverified or missing email" do
      unverified = Vintage::SocialAuth.subject(profile("502", "dkim", "ceo@example.test", verified: false))
      hidden = Vintage::SocialAuth.subject(profile("503", "priya"))

      User.find!(unverified.to_i64).email.should eq "502+dkim@users.noreply.github.com"
      User.find!(hidden.to_i64).email.should eq "503+priya@users.noreply.github.com"
    end
  end

  describe ".safe_path" do
    it "keeps a path on this site" do
      Vintage::SocialAuth.safe_path("/acme/inbox?repo=platform").should eq "/acme/inbox?repo=platform"
    end

    it "drops anything that could lead elsewhere" do
      [nil, "", "https://evil.example/", "//evil.example/", "/\\evil.example", "acme/inbox", "/a\nb", "/" + "a" * 600].each do |path|
        Vintage::SocialAuth.safe_path(path).should be_nil
      end
    end
  end

  describe ".ensure_provider" do
    it "registers GitHub sign-in once the app exists, with the app's client id" do
      Vintage::SocialAuth.ensure_provider.should be_false
      Authly.config.social_providers.has_key?("github").should be_false

      Fixtures.app
      Vintage::SocialAuth.ensure_provider.should be_true
      Authly.config.social_providers["github"].client_id.should eq "Iv1.client"
    end
  end
end
