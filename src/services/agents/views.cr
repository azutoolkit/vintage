require "json"

module Vintage
  module Agents
    # What an agent is answered with. The MCP tools and the REST API return the same records.
    module Views
      record RepositoryInfo, name : String, default_branch : String, landing : Bool do
        include JSON::Serializable
      end

      record Repositories, repositories : Array(RepositoryInfo) do
        include JSON::Serializable
      end

      record Submitted, review : String, number : Int32, revision : Int32, url : String, message : String,
        tasks_answered : Array(Int64) do
        include JSON::Serializable
      end

      record CommentInfo, author : String, by : String, body : String, instruction : Bool, at : Time? do
        include JSON::Serializable
      end

      record ThreadInfo, id : Int64, state : String, outdated : Bool, path : String?, line : Int32?, side : String,
        snippet : String?, comments : Array(CommentInfo), task : Int64?, task_state : String?, attempts : Int32 do
        include JSON::Serializable
      end

      record RevisionInfo, number : Int32, state : String, head_sha : String?, error : String?, risk : String?,
        files : Int32, additions : Int32, deletions : Int32 do
        include JSON::Serializable
      end

      record PolicyInfo, state : String, satisfied : Bool, needs : Array(String) do
        include JSON::Serializable
      end

      record CheckInfo, name : String, state : String, summary : String? do
        include JSON::Serializable
      end

      # `state` is one of not_requested, requested (waiting for approvals), queued, testing, failed, conflict,
      # landed. `detail` says it in a sentence; `checks` is what CI reported on the commit under test.
      record LandingInfo, state : String, detail : String?, requested_by : String?, requested_at : Time?,
        checks : Array(CheckInfo) do
        include JSON::Serializable
      end

      # How the review's change proves itself, and what the latest revision's proof showed. `state` is
      # building, testing, proved, unproved or cancelled; nil before the latest revision is proved.
      record ProofInfo, kind : String, tests : Array(String), state : String?, reason : String? do
        include JSON::Serializable
      end

      # The trust the policy offers the review's agent: `earned` proved landings since its last strike, of `needed`;
      # `applies` when it lowered what the latest revision needs.
      record TrustInfo, rule : String, earned : Int32, needed : Int32, trusted : Bool, applies : Bool do
        include JSON::Serializable
      end

      record Feedback, review : String, number : Int32, title : String, status : String, repository : String,
        base : String, branch : String?, author : String, url : String, revision : RevisionInfo?,
        policy : PolicyInfo, landing : LandingInfo, threads : Array(ThreadInfo),
        pull_request_url : String? = nil, proof : ProofInfo? = nil, trust : TrustInfo? = nil do
        include JSON::Serializable
      end

      record TaskInfo, id : Int64, kind : String, review : String, number : Int32, title : String, repository : String,
        base : String, branch : String?, head_sha : String?, thread : Int64?, path : String?, line : Int32?,
        snippet : String?, instruction : String, asked_by : String?, attempt : Int32, attempts_allowed : Int32,
        resumed : Bool do
        include JSON::Serializable
      end

      # `task` is written as null when there is none, so "nothing to do" reads the same for every caller.
      @[JSON::Serializable::Options(emit_nulls: true)]
      record Work, task : TaskInfo?, message : String do
        include JSON::Serializable
      end

      record Done, ok : Bool, message : String do
        include JSON::Serializable
      end
    end
  end
end
