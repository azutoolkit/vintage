require "azu/joobq"

module Vintage
  # Brings one installation's organization, repositories, members and teams in line with GitHub.
  struct SyncInstallationJob
    include JoobQ::Job
    include Azu::Jobs::Traced

    @queue = "sync"
    @retries = 5
    @max_retries = 5

    getter installation_id : Int64

    def initialize(@installation_id : Int64)
    end

    def perform
      Organizations::Sync.new.run(installation_id)
    end
  end
end
