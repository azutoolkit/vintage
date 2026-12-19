# Seed: demo_reviews (development)
# Load through azu db:seed so application configuration and schema are available.
#
# Real Git repositories for three of the demo organization's repositories, written to the local host's
# directory (VINTAGE_LOCAL_REPOSITORIES, data/local by default), and three reviews read from them: one with
# two revisions and claims, one with a renamed file, one small configuration change. Nothing here talks to GitHub.
# Safe to run again: a review whose title exists is kept.
require "../../../vintage"

module DemoReviews
  VERIFIER = <<-RUST
    //! Verifies session tokens issued by the identity service.

    use crate::auth::keys::KeySet;
    use crate::auth::{AuthError, Claims, Token};
    use crate::crypto::hmac_sha256;
    use crate::time::now_unix;

    /// Tokens issued further in the future than this are refused.
    const MAX_CLOCK_SKEW_SECS: u64 = 5;

    /// Splits a compact token into its three parts.
    pub fn parse(raw: &str) -> Result<Token, AuthError> {
        let mut parts = raw.split('.');
        let header = parts.next().ok_or(AuthError::Malformed)?;
        let payload = parts.next().ok_or(AuthError::Malformed)?;
        let signature = parts.next().ok_or(AuthError::Malformed)?;
        if parts.next().is_some() {
            return Err(AuthError::Malformed);
        }
        Token::from_parts(header, payload, signature)
    }

    fn check_issued_at(claims: &Claims) -> Result<(), AuthError> {
        if claims.iat > now_unix() + MAX_CLOCK_SKEW_SECS {
            return Err(AuthError::IssuedInFuture);
        }
        Ok(())
    }

    fn verify_signature(token: &Token, keys: &KeySet) -> Result<Claims, AuthError> {
        let key = keys.current();
        let digest = hmac_sha256(key.secret(), token.signing_input());
        if digest == token.signature {
            return Ok(token.claims.clone());
        }
        Err(AuthError::BadSignature)
    }

    /// Verifies a token and returns its claims.
    pub fn verify(token: &Token, keys: &KeySet) -> Result<Claims, AuthError> {
        let claims = verify_signature(token, keys)?;
        check_issued_at(&claims)?;
        Ok(claims)
    }

    RUST

  VERIFIER_V1 = VERIFIER
    .sub("use crate::auth::keys::KeySet;\n", "use crate::auth::keys::KeySet;\nuse crate::auth::nonce::NonceCache;\n")
    .sub("const MAX_CLOCK_SKEW_SECS: u64 = 5;\n",
      "const MAX_CLOCK_SKEW_SECS: u64 = 5;\n\n/// A token older than this, or one seen before within it, is refused.\nconst REPLAY_WINDOW_SECS: u64 = 30;\n")
    .sub("    let key = keys.current();\n", "    let key = keys.by_kid(&token.header.kid).ok_or(AuthError::UnknownKey)?;\n")
    .sub("pub fn verify(token: &Token, keys: &KeySet) -> Result<Claims, AuthError> {\n    let claims = verify_signature(token, keys)?;\n    check_issued_at(&claims)?;\n",
      "pub fn verify(token: &Token, keys: &KeySet, seen: &NonceCache) -> Result<Claims, AuthError> {\n    let claims = verify_signature(token, keys)?;\n    check_issued_at(&claims)?;\n" \
      "    let age = now_unix().saturating_sub(claims.iat);\n    if age > REPLAY_WINDOW_SECS {\n        return Err(AuthError::Expired);\n    }\n" \
      "    if !seen.insert(claims.jti, REPLAY_WINDOW_SECS) {\n        return Err(AuthError::Replayed);\n    }\n")

  VERIFIER_V2 = VERIFIER_V1
    .sub("use crate::time::now_unix;\n", "use crate::time::now_unix;\nuse subtle::ConstantTimeEq;\n")
    .sub("    if digest == token.signature {\n        return Ok(token.claims.clone());\n    }\n    Err(AuthError::BadSignature)\n",
      "    if digest.ct_eq(&token.signature).unwrap_u8() == 0 {\n        return Err(AuthError::BadSignature);\n    }\n    Ok(token.claims.clone())\n")

  AUTH_MOD = <<-RUST
    pub mod keys;
    pub mod token_verifier;

    #[derive(Debug, PartialEq)]
    pub enum AuthError {
        Malformed,
        BadSignature,
        IssuedInFuture,
    }

    RUST

  PROTO = <<-PROTO
    syntax = "proto3";

    package acme.session.v2;

    // The claims carried by a session token.
    message SessionToken {
      string subject = 1;
      int64 issued_at = 2;
    }

    PROTO

  CARGO = <<-TOML
    [package]
    name = "platform"
    version = "4.18.0"
    edition = "2021"

    [dependencies]
    hmac = "0.12"
    prost = "0.13"
    sha2 = "0.10"
    thiserror = "1"

    TOML

  REPLAY_TEST = <<-RUST
    use platform::auth::nonce::NonceCache;
    use platform::auth::token_verifier::verify;
    use platform::auth::AuthError;
    use platform::testing::{keys, token_issued};

    #[test]
    fn accepts_a_fresh_token_once() {
        let seen = NonceCache::in_memory();
        let token = token_issued(5);
        assert!(verify(&token, &keys(), &seen).is_ok());
    }

    #[test]
    fn rejects_a_token_seen_before() {
        let seen = NonceCache::in_memory();
        let token = token_issued(5);
        verify(&token, &keys(), &seen).unwrap();
        assert_eq!(verify(&token, &keys(), &seen), Err(AuthError::Replayed));
    }

    #[test]
    fn rejects_a_token_older_than_the_window() {
        let seen = NonceCache::in_memory();
        let token = token_issued(31);
        assert_eq!(verify(&token, &keys(), &seen), Err(AuthError::Expired));
    }

    #[test]
    fn rejects_an_unknown_key_id() {
        let seen = NonceCache::in_memory();
        let token = token_issued(5).with_kid("retired-2023");
        assert_eq!(verify(&token, &keys(), &seen), Err(AuthError::UnknownKey));
    }

    RUST

  RETRY = <<-TS
    export interface RetryPolicy {
      attempts: number;
      baseDelayMs: number;
    }

    export const defaultRetryPolicy: RetryPolicy = { attempts: 3, baseDelayMs: 200 };

    // Delay before the given attempt (1-based).
    export function delayFor(policy: RetryPolicy, attempt: number): number {
      return policy.baseDelayMs * 2 ** (attempt - 1);
    }

    export async function withRetry<T>(policy: RetryPolicy, run: () => Promise<T>): Promise<T> {
      let lastError: unknown;
      for (let attempt = 1; attempt <= policy.attempts; attempt++) {
        try {
          return await run();
        } catch (error) {
          lastError = error;
          await new Promise((resolve) => setTimeout(resolve, delayFor(policy, attempt)));
        }
      }
      throw lastError;
    }

    TS

  CLIENT = <<-TS
    import { defaultRetryPolicy, withRetry } from "./retryPolicy";

    export async function getJson<T>(url: string): Promise<T> {
      return withRetry(defaultRetryPolicy, async () => {
        const response = await fetch(url, { headers: { accept: "application/json" } });
        if (!response.ok) {
          throw new Error(`GET ${url} answered ${response.status}`);
        }
        return (await response.json()) as T;
      });
    }

    TS

  GATEWAY = <<-YAML
    gateway:
      replicas: 3
      listen: 8443
      upstream:
        connectTimeout: 2s
        requestTimeout: 10s
        idleTimeout: 60s
      limits:
        requestsPerSecond: 400
        burst: 800

    YAML

  GATEWAY_README = <<-MD
    # API gateway

    Terminates TLS and forwards to the platform services.

    | Setting | Value |
    | --- | --- |
    | Request timeout | 10 seconds |
    | Idle timeout | 60 seconds |

    MD

  # The platform repository's own rule, added to the organization's: wire formats go past the data platform team.
  PLATFORM_POLICY = <<-YAML
    rules:
      - name: wire-format
        when:
          paths: ["proto/**"]
        require:
          team: data-platform
          approvals: 1

    YAML

  ONBOARDING = <<-MARKDOWN
    # Your first week

    1. Ask your lead for access to the staging enviroment.
    2. You will recieve an invitation to the on-call rota after two weeks.
    3. Read the runbook: https://wiki.acme.test/runbok

    Questions go to #eng-help.

    MARKDOWN

  def self.run : Nil
    root = Azu::Env.fetch(Vintage::Hosts::LOCAL, "data/local")
    host = Vintage::Hosts::Local.new(root)
    Vintage::Hosts.current = host
    Vintage::Background.inline = true
    organization = Organization.find_by(slug: "acme") || return puts("Seed demo_reviews: run demo_organization first")

    platform(host, organization)
    web(host, organization)
    infra(host, organization)
    docs(host, organization)
    puts "Seed demo_reviews: repositories in #{root}, mirrors in #{Vintage::Git::Mirror.root}"
  end

  private def self.platform(host, organization) : Nil
    repository, workshop = prepare(host, organization, "platform") || return
    title = "Pin JWT verification to the key id and add a 30-second replay window"
    return if Review.exists?(organization_id: organization.id.not_nil!, title: title)

    workshop.commit("main", "Session tokens: verify against the current key", {
      "Cargo.toml" => CARGO, "src/auth/mod.rs" => AUTH_MOD, "src/auth/token_verifier.rs" => VERIFIER,
      "proto/session_v2.proto" => PROTO, "README.md" => "# platform\n\nThe services behind acme's API.\n",
      ".vintage/policy.yml" => PLATFORM_POLICY,
    }, author: "dkim", at: 9.days.ago) unless workshop.tip("main")
    workshop.commit("sec/replay-window", "Verify by key id, reject replays", {
      "src/auth/token_verifier.rs" => VERIFIER_V1,
      "src/auth/mod.rs"            => AUTH_MOD
        .sub("pub mod keys;\n", "pub mod keys;\npub mod nonce;\n")
        .sub("    IssuedInFuture,\n", "    IssuedInFuture,\n    UnknownKey,\n    Expired,\n    Replayed,\n"),
      "proto/session_v2.proto"    => PROTO.sub("  int64 issued_at = 2;\n", "  int64 issued_at = 2;\n  string key_id = 3;\n  string nonce = 4;\n  reserved 9;\n"),
      "tests/auth_replay_test.rs" => REPLAY_TEST,
    }, from: "main", author: "priya", at: 26.minutes.ago)
    review = submit(repository, "priya", title, "sec/replay-window",
      "Verification now picks the signing key by the token's key id and rejects tokens that are older than 30 seconds or were seen before.",
      "Key rotation on 14 January leaves two keys live at once. Checking only the current key would reject valid sessions. The replay window closes the reuse gap in SEC-311.",
      <<-CLAIMS)
        The key is looked up by key id, and an unknown key id is rejected src/auth/token_verifier.rs:36
        Signatures are compared in constant time src/auth/token_verifier.rs:38
        Tokens older than 30 seconds, or seen before, are rejected src/auth/token_verifier.rs:49
        No caller relies on verifying against the current key only
        CLAIMS

    workshop.commit("sec/replay-window", "Compare signatures in constant time", {
      "src/auth/token_verifier.rs" => VERIFIER_V2,
      "Cargo.toml"                 => CARGO.sub("sha2 = \"0.10\"\n", "sha2 = \"0.10\"\nsubtle = \"2.6\"\n"),
    }, author: "priya", at: 4.minutes.ago)
    Vintage::Reviews::Submit.new.revise(Review.find!(review.id), Vintage::Reviews::Author.new(Review::USER, "priya"))
    backdate(review, opened: 24.minutes.ago, revisions: [24.minutes.ago, 4.minutes.ago])
  end

  private def self.web(host, organization) : Nil
    repository, workshop = prepare(host, organization, "web") || return
    title = "Move the retry policy out of the HTTP client and call it backoff"
    return if Review.exists?(organization_id: organization.id.not_nil!, title: title)

    workshop.commit("main", "HTTP client with retries", {
      "src/http/retryPolicy.ts" => RETRY, "src/http/client.ts" => CLIENT,
      "package.json" => %({\n  "name": "web",\n  "private": true\n}\n),
    }, author: "jonas", at: 12.days.ago) unless workshop.tip("main")
    workshop.commit("refactor/backoff", "Rename retryPolicy to backoff, cap the delay", {
      "src/http/retryPolicy.ts" => nil,
      "src/lib/backoff.ts"      => RETRY
        .sub("  baseDelayMs: number;\n", "  baseDelayMs: number;\n  maxDelayMs: number;\n")
        .sub("{ attempts: 3, baseDelayMs: 200 }", "{ attempts: 3, baseDelayMs: 200, maxDelayMs: 5_000 }")
        .sub("  return policy.baseDelayMs * 2 ** (attempt - 1);\n", "  return Math.min(policy.maxDelayMs, policy.baseDelayMs * 2 ** (attempt - 1));\n"),
      "src/http/client.ts" => CLIENT.sub(%(from "./retryPolicy"), %(from "../lib/backoff")),
    }, from: "main", author: "jonas", at: 3.hours.ago)
    review = submit(repository, "jonas", title, "refactor/backoff",
      "The retry policy moves from src/http to src/lib/backoff.ts so the queue worker can use it, and the delay is capped at five seconds.",
      "The worker needs the same backoff, and an uncapped delay made the last retry of a long job wait for minutes.")
    backdate(review, opened: 3.hours.ago, revisions: [3.hours.ago])
  end

  private def self.infra(host, organization) : Nil
    repository, workshop = prepare(host, organization, "infra") || return
    title = "Raise the gateway's request timeout to 30 seconds"
    return if Review.exists?(organization_id: organization.id.not_nil!, title: title)

    workshop.commit("main", "Gateway chart", {"gateway/values.yaml" => GATEWAY, "gateway/README.md" => GATEWAY_README},
      author: "dkim", at: 20.days.ago) unless workshop.tip("main")
    workshop.commit("gateway-timeout", "Gateway: 30s request timeout", {
      "gateway/values.yaml" => GATEWAY.sub("requestTimeout: 10s", "requestTimeout: 30s"),
      "gateway/README.md"   => GATEWAY_README.sub("| Request timeout | 10 seconds |", "| Request timeout | 30 seconds |"),
    }, from: "main", author: "dkim", at: 2.days.ago)
    review = submit(repository, "dkim", title, "gateway-timeout",
      "The API gateway waits 30 seconds for an upstream answer instead of 10.",
      "Report exports take up to 22 seconds and were cut off at the gateway.")
    backdate(review, opened: 2.days.ago, revisions: [2.days.ago])
  end

  private def self.docs(host, organization) : Nil
    repository, workshop = prepare(host, organization, "docs") || return
    title = "Fix typos and a dead link in the onboarding guide"
    return if Review.exists?(organization_id: organization.id.not_nil!, title: title)

    workshop.commit("main", "Onboarding guide", {"guides/onboarding.md" => ONBOARDING}, author: "mchen", at: 30.days.ago) unless workshop.tip("main")
    workshop.commit("typos", "Onboarding: typos and the runbook link", {
      "guides/onboarding.md" => ONBOARDING
        .sub("enviroment", "environment").sub("recieve", "receive")
        .sub("https://wiki.acme.test/runbok", "https://wiki.acme.test/runbook"),
    }, from: "main", author: "mchen", at: 5.hours.ago)
    review = submit(repository, "mchen", title, "typos",
      "Two typos and the link to the on-call runbook are fixed in the onboarding guide.", "New joiners reported the dead link.")
    backdate(review, opened: 5.hours.ago, revisions: [5.hours.ago])
  end

  private def self.prepare(host, organization, name : String) : {Repository, Vintage::Hosts::Workshop}?
    repository = Repository.find_by(organization_id: organization.id.not_nil!, name: name) || return
    {repository, Vintage::Hosts::Workshop.for(host, repository)}
  end

  private def self.submit(repository, author : String, title : String, branch : String, intent : String, why : String,
                          claims : String = "") : Review
    Vintage::Reviews::Submit.new.open(repository, Vintage::Reviews::Author.new(Review::USER, author), title, branch,
      intent: intent, why: why, claims: Vintage::Reviews::Claims.parse(claims)).review
  end

  # Spreads the reviews over the last days, so the inbox does not read "just now" on every row.
  private def self.backdate(review : Review, opened : Time, revisions : Array(Time)) : Nil
    Review.where(id: review.id.not_nil!).update_all(created_at: opened, updated_at: revisions.last)
    Revision.where(review_id: review.id.not_nil!).order(number: :asc).all.each_with_index do |revision, index|
      at = revisions[index]? || revisions.last
      Revision.where(id: revision.id.not_nil!).update_all(created_at: at, updated_at: at)
    end
  end
end

DemoReviews.run
