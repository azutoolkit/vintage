require "azu/joobq"

module Vintage
  # Has a model read one revision against the repository's `INVARIANTS.md` (`Invariants::Check`).
  struct CheckInvariantsJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "model-check"
    @retries = 0
    @max_retries = 0

    getter revision_id : Int64

    def initialize(@revision_id : Int64)
    end

    def perform
      Invariants::Check.new.run(revision_id)
    end
  end
end
