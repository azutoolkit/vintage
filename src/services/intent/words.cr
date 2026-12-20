module Vintage
  module Intent
    # The vocabulary the rules read a review's words with. A word matches on its own, lower-cased, and also without
    # a trailing "s" ("tokens" is "token"). Changing a list changes what the check answers: raise `VERSION`.
    module Words
      # A title or intent that names one of these, and no `BEHAVIOUR` word, says the change is mechanical. The
      # value is how the finding's sentence says it.
      MECHANICAL = {
        "typo" => "fixes a typo", "spelling" => "fixes a typo", "misspelling" => "fixes a typo",
        "doc" => "only changes docs", "docs" => "only changes docs", "documentation" => "only changes docs",
        "readme" => "only changes docs", "changelog" => "only changes docs", "docstring" => "only changes docs",
        "comment" => "only changes comments", "comments" => "only changes comments",
        "format" => "only changes formatting", "formatting" => "only changes formatting",
        "formatted" => "only changes formatting", "reformat" => "only changes formatting",
        "lint" => "only changes formatting", "linting" => "only changes formatting", "linter" => "only changes formatting",
        "whitespace" => "only changes formatting", "indentation" => "only changes formatting",
        "test" => "only changes tests", "testing" => "only changes tests", "spec" => "only changes tests",
        "bump" => "only updates dependencies", "bumped" => "only updates dependencies",
        "dependency" => "only updates dependencies", "dependencies" => "only updates dependencies",
        "deps" => "only updates dependencies", "lockfile" => "only updates dependencies",
        "regenerate" => "only regenerates files", "regenerated" => "only regenerates files",
        "regen" => "only regenerates files", "codegen" => "only regenerates files",
      }

      # Words that say the change does something: with one of them, or with a word of `SECURITY` or `API`, the stated
      # scope is not mechanical.
      BEHAVIOUR = Set{
        "add", "added", "adding", "implement", "implemented", "implementing", "introduce", "introduced", "feature",
        "support", "refactor", "refactored", "refactoring", "rewrite", "rewrote", "handle", "handled", "handling",
        "bug", "bugfix", "crash", "error", "fail", "failure", "behavior", "behaviour", "logic", "allow", "enable",
        "disable", "validate", "validation", "fix", "fixes", "fixed", "check", "verify", "compute", "calculate",
        "parse", "return", "raise", "send", "store", "save", "load", "create", "delete", "improve",
        "optimize", "optimise", "speed", "prevent", "ensure", "require", "guard", "limit", "retry", "reject",
        "accept", "skip", "switch", "replace", "migrate", "cache", "protect",
      }

      # A mechanical word that `fix` goes with without the change doing anything else ("Fix typo", "Fix lint").
      FIXES = Set{"typo", "spelling", "misspelling", "lint", "linting", "formatting", "whitespace", "indentation", "comment", "doc", "docs"}

      # What a review that touches security-sensitive code says about it.
      SECURITY = Set{
        "auth", "authn", "authz", "authentication", "authenticate", "authenticated", "authorization", "authorize",
        "authorized", "login", "logout", "signin", "signup", "session", "token", "password", "passwd", "permission",
        "csrf", "xss", "crypto", "cryptography", "encrypt", "encryption", "decrypt", "secret", "credential", "security",
        "secure", "oauth", "jwt", "cookie", "certificate", "cert", "tls", "ssl", "sanitize", "sanitise", "escape",
        "escaping", "injection", "vulnerability", "cve", "acl", "rbac", "role", "access", "privilege", "mfa", "2fa",
        "otp", "saml", "sso", "harden", "hardening",
      }

      # What a review that changes the public API says about it.
      API = Set{
        "api", "interface", "signature", "endpoint", "route", "schema", "breaking", "contract", "public", "export",
        "exported", "deprecate", "deprecated", "deprecation", "protocol", "rpc", "graphql", "sdk", "openapi",
      }

      # The words of `text`, lower-cased.
      def self.of(text : String) : Set(String)
        found = Set(String).new
        text.downcase.scan(/[a-z0-9]+/) { |match| found << match[0] }
        found
      end

      # Whether one of `words` is in `list`, as written or without a trailing "s".
      def self.any?(words : Set(String), list : Set(String)) : Bool
        words.any? { |word| list.includes?(word) || (word.size > 3 && word.ends_with?('s') && list.includes?(word.rchop('s'))) }
      end
    end
  end
end
