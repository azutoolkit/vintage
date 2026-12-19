module Vintage
  module Proofs
    # What a proof says, to the reviewer, the agent and the review's owner.
    module Words
      def self.passes_without : String
        "The tests pass without the change, so they do not show what it fixes."
      end

      def self.fails_with(said : Array(String)) : String
        "The change fails its own tests: #{said.join("; ")}."
      end

      def self.not_changed(paths : Array(String)) : String
        "#{list(paths)} #{paths.size == 1 ? "is" : "are"} not added or changed by this revision: a fix is proved with the tests it brings."
      end

      def self.touches_tests(paths : Array(String)) : String
        "It changes #{list(paths)}: a refactor is proved by the tests as they were."
      end

      def self.conflicts(branch : String, paths : Array(String)) : String
        "It no longer merges into #{branch}: #{Landing::Failure.shown(paths)} #{paths.size == 1 ? "conflicts" : "conflict"}."
      end

      def self.no_branch(branch : String) : String
        "The repository has no branch “#{branch}” to prove the change on."
      end

      def self.could_not_build : String
        "Vintage could not build the commits to prove it on."
      end

      def self.proved(proof : Proof) : String
        if proof.fix?
          "The tests fail without the change and pass with it."
        else
          "The tests, unchanged, pass with the change."
        end
      end

      # The repair an agent is asked for when its change did not prove itself.
      def self.repair(review : Review, reason : String) : String
        "#{review.label} did not prove itself. #{reason} Fix the change or its tests on #{review.source_ref || "its branch"}, " \
        "push, and submit the new commit as a revision of #{review.label} with this task in `answers`."
      end

      private def self.list(paths : Array(String)) : String
        Landing::Failure.shown(paths)
      end
    end
  end
end
