require "json"

module Vintage
  # Proof-carrying changes. A review may say how its change proves itself; Vintage then builds commits for each
  # revision (`Build`), lets the repository's CI run on them and decides what they showed (`Step`).
  #
  # A fix names the tests that show the bug: CI must fail on the default branch with only those tests added,
  # and pass with the whole change merged. A refactor changes no test, and CI must pass with it merged.
  module Proofs
    MAX_TESTS = 20

    # What a review says about its proof: the kind and the test files.
    record Declaration, kind : String, tests : Array(String) do
      include JSON::Serializable
    end

    # What a call says about a review's proof: nothing (`keep`), a new declaration, or none any more.
    record Change, given : Bool, declaration : Declaration? do
      def self.keep : Change
        new(false, nil)
      end
    end

    class Refused < Exception
    end

    # Checks a declaration before it is stored. What the revision really changes is checked when it is proved.
    def self.declaration(kind : String, tests : Array(String)) : Declaration
      raise Refused.new("A proof's `kind` is “fix” or “refactor”") unless kind.in?(Proof::KINDS)
      paths = tests.map(&.strip).reject(&.empty?).uniq
      if kind == Proof::REFACTOR
        raise Refused.new("A refactor is proved by the tests as they are: give no `tests`") unless paths.empty?
        return Declaration.new(kind, paths)
      end
      raise Refused.new("A fix names the test files that show the bug in `tests`") if paths.empty?
      raise Refused.new("A proof names at most #{MAX_TESTS} test files") if paths.size > MAX_TESTS
      paths.each do |path|
        unless path.size <= 500 && !path.starts_with?('/') && !path.starts_with?('-') && !path.includes?('\0') &&
               !path.split('/').any?(&.in?("", ".", ".."))
          raise Refused.new("“#{path[0, 80]}” is not a file path in the repository")
        end
        unless path.matches?(Semantic::Classifier::TESTS)
          raise Refused.new("“#{path}” does not look like a test file (a path under test/ or spec/, or one ending in _test or _spec)")
        end
      end
      Declaration.new(kind, paths)
    end

    # Stores what a review says about its proof; nil takes it away. Revisions read from now on are proved with it.
    def self.declare(review : Review, declaration : Declaration?) : Nil
      kind = declaration.try(&.kind)
      tests = declaration.try(&.tests.to_json)
      Review.where(id: review.id.not_nil!).update_all(proof_kind: kind, proof_tests: tests, updated_at: Time.utc)
      review.proof_kind = kind
      review.proof_tests = tests
    end

    def self.declared(review : Review) : Declaration?
      kind = review.proof_kind || return
      tests = review.proof_tests.try { |json| Array(String).from_json(json) } || [] of String
      Declaration.new(kind, tests)
    end

    # Starts proving a revision that has just been read, when its review declared a proof. Earlier revisions'
    # proofs that are still running stop: a proof belongs to one revision.
    def self.start(review : Review, revision : Revision) : Proof?
      declaration = declared(review) || return
      revision_id = revision.id.not_nil!
      Proof.where(review_id: review.id.not_nil!, state: Proof::LIVE).all.each do |earlier|
        next if earlier.revision_id == revision_id
        Step.finish(earlier, Proof::CANCELLED, "A newer revision is being proved.")
      end
      id = VintageDB.insert.into(:proofs).values(
        review_id: review.id.not_nil!, revision_id: revision_id, repository_id: review.repository_id,
        kind: declaration.kind, tests: declaration.tests.to_json, state: Proof::BUILDING,
        created_at: Time.utc, updated_at: Time.utc,
      ).on_conflict(:revision_id).do_nothing.back(:id).get(Int64)
      return unless id
      Live.review(review, "proof")
      Background.prove(id)
      Proof.find?(id)
    end

    # The proof of a revision, when there is one.
    def self.of(revision : Revision) : Proof?
      Proof.find_by(revision_id: revision.id.not_nil!)
    end

    # Decides every running proof of a repository whose checks may have changed.
    def self.step(repository : Repository, host : Hosts::Host = Hosts.current) : Nil
      Proof.where(repository_id: repository.id.not_nil!, state: Proof::TESTING).all.each do |proof|
        Step.new(host).run(proof)
      end
    end

    # The commits running proofs wait on, for the poller to ask GitHub about.
    def self.watched(repository : Repository) : Array(String)
      Proof.where(repository_id: repository.id.not_nil!, state: Proof::TESTING).all
        .flat_map { |proof| [proof.without_sha, proof.with_sha].compact }
    end

    # `vintage/landing/proof-12-3-with`: under the pattern CI already runs on for landing.
    def self.branch(review : Review, revision : Revision, side : String) : String
      "vintage/landing/proof-#{review.number}-#{revision.number}-#{side}"
    end
  end
end
