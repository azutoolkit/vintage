require "azu/joobq"

module Vintage
  # Reads a revision's diff from Git and stores it (`Revisions::Derive`).
  struct DeriveRevisionJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "revisions"
    @retries = 2
    @max_retries = 2

    getter revision_id : Int64

    def initialize(@revision_id : Int64)
    end

    def perform
      Revisions::Derive.new.run(revision_id)
    end
  end
end
