require "authly"
require "crypto/bcrypt/password"

module Vintage
  # Sign-in with GitHub. Authly runs the OAuth exchange; this module decides which user the GitHub account is and
  # where the browser goes next. The client id and secret are the GitHub App's own (`GitHub::Credentials`).
  module SocialAuth
    LABELS = {"github" => "GitHub"}

    # What Authly gets as the subject when no account can be signed in.
    NO_ACCOUNT = "none"

    AFTER_SIGN_IN = "/orgs"

    @@registered : String? = nil
    @@lock = Mutex.new

    def self.callback_url(provider : String) : String
      "#{ENV.fetch("APP_URL", "http://localhost:4000").rstrip('/')}/auth/#{provider}/callback"
    end

    # Registers the GitHub provider from the app's current credentials. They can arrive after boot (the setup page
    # stores them), so the sign-in endpoints call this on each request; it does work only when they changed.
    def self.ensure_provider : Bool
      credentials = GitHub::Credentials.current
      @@lock.synchronize do
        if credentials.nil?
          Authly.config.social_providers.delete("github")
          @@registered = nil
          return false
        end

        if @@registered != credentials.client_id
          Authly.config.register_social_provider(
            Authly::Social::GitHub.new(client_id: credentials.client_id, client_secret: credentials.client_secret,
              redirect_uri: callback_url("github"))
          )
          @@registered = credentials.client_id
        end
        true
      end
    end

    # The user a GitHub profile signs in as: the one already linked to this GitHub account, else a new one.
    # An existing account is never joined by email: whoever controls an address on GitHub would get that account.
    def self.subject(profile : Authly::SocialProfile) : String
      key = "#{profile.provider}:#{profile.uid}"
      user = Identity.find_by(provider_uid: key).try { |identity| User.find?(identity.user_id) } || create(profile, key)
      remember(user, profile)
      user.id.to_s
    rescue ex
      Log.error(exception: ex) { "social sign-in: could not resolve the user" }
      NO_ACCOUNT
    end

    def self.sign_in(context : HTTP::Server::Context, subject : String) : Nil
      if user_id = subject.to_i64?
        session = Session.session.current_session
        destination = safe_path(session.return_to) || AFTER_SIGN_IN
        session.return_to = nil
        session.user_id = user_id
        Session.session.regenerate_id # a new session id, so a planted one is worthless (session fixation)
        continue_to(context, destination)
      else
        Session.session.flash["error"] = "GitHub sign-in did not complete. Try again."
        continue_to(context, "/login")
      end
    end

    # A path on this site, or nil: `return_to` is only ever followed when it cannot lead elsewhere.
    def self.safe_path(path : String?) : String?
      return unless path
      return unless path.starts_with?('/') && !path.starts_with?("//") && !path.includes?('\\')
      return if path.bytesize > 512 || path.each_char.any?(&.control?)
      path
    end

    private def self.create(profile : Authly::SocialProfile, key : String) : User
      VintageDB.transaction do
        user = User.new(email: email_for(profile), password_digest: Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s)
        user.save!
        Identity.new(user_id: user.id.not_nil!, provider: profile.provider, uid: profile.uid, provider_uid: key).save!
        user
      end.as(User)
    end

    # The verified address when no account uses it yet, else an address only this GitHub account can have.
    private def self.email_for(profile : Authly::SocialProfile) : String
      email = profile.email.try(&.strip.downcase).presence
      return email if email && profile.email_verified? && User.find_by(email: email).nil?
      "#{profile.uid}+#{profile.nickname.try(&.downcase) || "user"}@users.noreply.github.com"
    end

    private def self.remember(user : User, profile : Authly::SocialProfile) : Nil
      return unless profile.provider == "github"
      user.github_id = profile.uid.to_i64?
      user.login = profile.nickname.presence
      user.name = profile.name.presence
      user.avatar_url = profile.avatar_url.presence
      user.save!
    end

    # The provider's redirect is a cross-site navigation, so a SameSite=Strict session cookie set on this answer
    # is not sent along a redirect to our own page: sign-in would look as if it had not happened. A page that
    # sends the browser on is a navigation from this site, and the cookie goes with it. No script: it works
    # under a strict CSP.
    private def self.continue_to(context : HTTP::Server::Context, path : String) : Nil
      target = HTML.escape(path)
      response = context.response
      response.status_code = 200
      response.content_type = "text/html; charset=utf-8"
      response.headers["Cache-Control"] = "no-store"
      response.print %(<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=#{target}"><title>Signing in</title><a href="#{target}">Continue</a>)
    end
  end
end

Authly.configure do |config|
  config.secret_key = Azu::Env.secret("SOCIAL_AUTH_SECRET")
  config.social_owner_resolver = ->(profile : Authly::SocialProfile) : String? { Vintage::SocialAuth.subject(profile) }
  config.on_social_authenticated = ->(context : HTTP::Server::Context, _profile : Authly::SocialProfile, subject : String, _token : Authly::AccessToken?) : Nil {
    Vintage::SocialAuth.sign_in(context, subject)
  }
end
