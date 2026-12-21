require "azu/runs"

module Vintage
  module Proofs
    struct RunInput
      include JSON::Serializable

      getter proof_id : Int64

      def initialize(@proof_id : Int64)
      end
    end

    # Builds the commits of one proof. `Build#run` leaves a proof that is no longer building alone, so a repeated
    # attempt does nothing.
    class BuildActivity
      def perform(input : RunInput, context : JoobQPro::Workflows::ActivityContext) : Bool
        Build.new.run(input.proof_id)
        true
      end
    end

    # The build of a proof as a run on azu/runs, `proof-<id>`, started by the review's agent (or by Vintage).
    # `Step` still decides the proof, from what CI says about the commits.
    module Run
      NAME = "proof"

      Azu::Runs.define NAME do
        step :build, BuildActivity, retry: retry_policy(attempts: 3, initial: 5.seconds)
      end

      def self.start(proof_id : Int64) : String
        Azu::Runs.start(NAME, RunInput.new(proof_id), actor: actor(proof_id), id: "#{NAME}-#{proof_id}")
      end

      private def self.actor(proof_id : Int64) : Azu::Runs::Actor
        agent = Proof.find?(proof_id).try { |proof| Review.find?(proof.review_id) }.try(&.agent_id)
        agent ? Azu::Runs::Actor.new("agent:#{agent}", agent: true) : Azu::Runs::Actor.new("vintage")
      end
    end
  end
end
