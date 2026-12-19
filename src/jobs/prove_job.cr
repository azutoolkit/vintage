require "azu/joobq"

module Vintage
  # Builds and pushes the commits one revision is proved on (`Proofs::Build`).
  struct ProveJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "proof"
    @retries = 2
    @max_retries = 2

    getter proof_id : Int64

    def initialize(@proof_id : Int64)
    end

    def perform
      Proofs::Build.new.run(proof_id)
    end
  end
end
