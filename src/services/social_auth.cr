# Written by `azu generate auth --social`.
require "authly"
require "crypto/bcrypt/password"

module Vintage
  # Sign-in through GitHub. Authly runs the OAuth flow (configured at the end of this file);
  # this module decides which user an identity signs in as. A provider is on once its client id and
  # secret are in the environment.
  module SocialAuth
    LABELS = {"github" => "GitHub"}

    # Where a provider sends the browser back to. Register this address with the provider.
    def self.callback_url(provider : String) : String
      "#{ENV.fetch("APP_URL", "http://localhost:4000").rstrip('/')}/auth/#{provider}/callback"
    end

    # What Authly is told when no user matches: `sign_in` turns it into a message on the sign-in page.
    NO_ACCOUNT = "none"

    # The user id of an identity, as Authly's subject.
    #
    # - An identity seen before signs in as the user it belongs to.
    # - A new identity with a verified email nobody has makes a new user.
    # - A new identity whose email belongs to a user does NOT sign in as that user: whoever controls the
    #   address at the provider would own the account. Link identities from a signed-in page instead.
    def self.subject(profile : Authly::SocialProfile) : String
      key = "#{profile.provider}:#{profile.uid}"
      if identity = Identity.find_by(provider_uid: key)
        return identity.user_id.to_s
      end

      email = profile.email.try(&.strip.downcase).presence
      return NO_ACCOUNT unless email && profile.email_verified? && User.find_by(email: email).nil?

      # No password signs this user in: the digest is of a value nobody has.
      user = User.new(email: email, password_digest: Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s)
      user.save!
      user_id = user.id || return NO_ACCOUNT
      Identity.new(user_id: user_id, provider: profile.provider, uid: profile.uid, provider_uid: key).save!
      user_id.to_s
    rescue ex
      Log.error(exception: ex) { "social sign-in: could not resolve the user" }
      NO_ACCOUNT
    end

    def self.sign_in(context : HTTP::Server::Context, subject : String) : Nil
      if user_id = subject.to_i64?
        Session.session.current_session.user_id = user_id
        Session.session.regenerate_id # a new session id, so a planted one is worthless (session fixation)
        continue_to(context, "/account")
      else
        Session.session.flash["error"] = "No account matches that sign-in. Sign up, or sign in with your password."
        continue_to(context, "/login")
      end
    end

    # A page, not a redirect: the provider sent the browser here from another site, and a browser does
    # not send the SameSite=Strict session cookie this response sets along a redirect that follows.
    private def self.continue_to(context : HTTP::Server::Context, path : String) : Nil
      response = context.response
      response.status_code = 200
      response.content_type = "text/html; charset=utf-8"
      response.headers["Cache-Control"] = "no-store"
      response.print %(<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=#{path}"><title>Signing in</title><a href="#{path}">Continue</a>)
    end
  end
end

Authly.configure do |config|
  # Signs the state that travels through the provider. Outside production it is random per process,
  # so a sign-in started before a restart fails; production refuses to boot without SOCIAL_AUTH_SECRET.
  # The state is kept in memory: behind several processes give Authly a shared `state_store`.
  config.secret_key = Azu::Env.secret("SOCIAL_AUTH_SECRET")

  if (id = ENV["GITHUB_CLIENT_ID"]?.presence) && (secret = ENV["GITHUB_CLIENT_SECRET"]?.presence)
    config.register_social_provider(
      Authly::Social::GitHub.new(client_id: id, client_secret: secret, redirect_uri: Vintage::SocialAuth.callback_url("github"))
    )
  end

  config.social_owner_resolver = ->(profile : Authly::SocialProfile) : String? { Vintage::SocialAuth.subject(profile) }
  config.on_social_authenticated = ->(context : HTTP::Server::Context, _profile : Authly::SocialProfile, subject : String, _token : Authly::AccessToken?) : Nil {
    Vintage::SocialAuth.sign_in(context, subject)
  }
end
