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

      record CommentInfo, author : String, by : String, body : String, instruction : Bool, at : Time?, id : Int64? = nil, deleted : Bool = false do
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

      # A reviewer agent's verdict on one revision. `counted` when its `approve` fills an approval the policy asks.
      record VerdictInfo, agent : String, verdict : String, revision : Int32, summary : String, counted : Bool, at : Time? do
        include JSON::Serializable
      end

      record Feedback, review : String, number : Int32, title : String, status : String, repository : String,
        base : String, branch : String?, author : String, url : String, revision : RevisionInfo?,
        policy : PolicyInfo, landing : LandingInfo, threads : Array(ThreadInfo),
        pull_request_url : String? = nil, proof : ProofInfo? = nil, trust : TrustInfo? = nil,
        agent_reviews : Array(VerdictInfo) = [] of VerdictInfo, intent : IntentInfo? = nil,
        model_check : ModelCheckInfo? = nil do
        include JSON::Serializable
      end

      # What a model read in the latest read revision (`revision`) against the repository's INVARIANTS.md, where
      # the organization switched that on; nil where it did not. `state` is pending, done, skipped, too_large,
      # refused or failed, with `reason` saying why for the last four. It is one model's reading: nothing in
      # Vintage is decided from it.
      record ModelCheckInfo, revision : String, state : String, reason : String?, model : String?, summary : String?,
        findings : Array(ModelFinding) do
        include JSON::Serializable
      end

      # `severity` is high (breaks an invariant as written), medium or low. `line` is 0 when it names none.
      record ModelFinding, invariant : String, path : String, line : Int32, severity : String, sentence : String do
        include JSON::Serializable
      end

      # What the intent check found the latest read revision (`revision`) does beyond what the review says. `checked`
      # is false until it has been checked; an empty `findings` then means it does what the review says.
      record IntentInfo, revision : String, checked : Bool, findings : Array(FindingInfo) do
        include JSON::Serializable
      end

      # One file that goes beyond what the review says: its `path`, the `tag` that does, and a `sentence` saying so.
      record FindingInfo, path : String, tag : String, sentence : String do
        include JSON::Serializable
      end

      # One line of a hunk: `kind` is `+`, `-` or ` `; `old` and `new` its numbers on each side (null on the side it
      # is not on). A thread is opened on `new` (side `new`) or on `old` (side `old`).
      # `match` is false for the line before or after a matching one.
      record SearchLine, line : Int32, text : String, match : Bool do
        include JSON::Serializable
      end

      record SearchFile, path : String, lines : Array(SearchLine) do
        include JSON::Serializable
      end

      # `cut`: more lines match than are listed. `problem`: why this repository has no answer.
      record SearchRepository, repository : String, commit : String, matches : Int32, cut : Bool, problem : String?,
        files : Array(SearchFile) do
        include JSON::Serializable
      end

      record Search, query : String, matches : Int32, repositories : Array(SearchRepository), not_searched : Array(String) do
        include JSON::Serializable
      end

      record DiffLine, kind : String, old : Int32?, new : Int32?, text : String do
        include JSON::Serializable
      end

      record DiffHunk, old_start : Int32, new_start : Int32, section : String, tags : Array(String), lines : Array(DiffLine) do
        include JSON::Serializable
      end

      # `binary` and `too_large` files are listed without hunks.
      record DiffFile, path : String, old_path : String?, change : String, risk : String?, tags : Array(String),
        additions : Int32, deletions : Int32, binary : Bool, too_large : Bool, hunks : Array(DiffHunk) do
        include JSON::Serializable
      end

      # The diff of the revision approvals and verdicts are given to. `truncated` when files were left out to keep the
      # answer small: `left_out` names them; ask again with `path`. `hidden` counts the files the organization's
      # rules keep from this agent: they are not in `files`, and a review with any is not this agent's to judge.
      record Diff, review : String, revision : Int32, head_sha : String, base_sha : String?, risk : String?,
        files : Array(DiffFile), truncated : Bool, left_out : Array(String), hidden : Int32 = 0 do
        include JSON::Serializable
      end

      # Who wrote the target branch's side of a conflict. `review`, `intent` and `why` are set for a commit Vintage landed.
      record ConflictSource, commit : String, author : String, title : String, review : String?, intent : String?, why : String? do
        include JSON::Serializable
      end

      # The three texts of one conflict, with the first line of a side in its file where that is known. `exact` is false
      # when the target branch's lines are gone: `sources` then names the commits that changed the file.
      record ConflictInfo, before : String, target : String, change : String, target_line : Int32?, change_line : Int32?,
        sources : Array(ConflictSource), exact : Bool, hint : String? do
        include JSON::Serializable
      end

      # `problem` says why a file has no conflicts to read (deleted on one side, not text, too large).
      record ConflictFile, path : String, problem : String?, conflicts : Array(ConflictInfo) do
        include JSON::Serializable
      end

      # What keeps a review from merging into `base`, at the commits `head_sha` and `target_sha`. `left_out` names files
      # that were left out to keep the answer small; `hidden` counts those the organization's rules keep from this agent.
      record Conflicts, review : String, base : String, merges : Bool, head_sha : String, target_sha : String,
        files : Array(ConflictFile), left_out : Array(String), hidden : Int32 do
        include JSON::Serializable
      end

      record Opened, ok : Bool, thread : Int64, message : String do
        include JSON::Serializable
      end

      record TaskInfo, id : Int64, kind : String, review : String, number : Int32, title : String, repository : String,
        base : String, branch : String?, head_sha : String?, thread : Int64?, path : String?, line : Int32?,
        snippet : String?, instruction : String, asked_by : String?, attempt : Int32, attempts_allowed : Int32,
        resumed : Bool do
        include JSON::Serializable
      end

      # One comment of a batch on a line. `context` is that line with the diff lines around it, each as sign,
      # number, two spaces, text; empty when the line is not in the latest diff any more.
      record BatchComment, task : Int64, thread : Int64?, line : Int32?, side : String, context : String, body : String do
        include JSON::Serializable
      end

      record BatchFile, path : String, comments : Array(BatchComment) do
        include JSON::Serializable
      end

      # A comment of a batch about the whole change; the reviewer's summary is the first.
      record BatchNote, task : Int64, thread : Int64?, body : String do
        include JSON::Serializable
      end

      # Comments a reviewer sent together: answer them with ONE revision (`batch: <id>`). What is common to all
      # of them is said once; `files` is in path order, each file's comments in line order.
      record Batch, id : Int64, review : String, number : Int32, repository : String, branch : String?, head_sha : String?,
        asked_by : String, summary : String?, tasks : Array(Int64), files : Array(BatchFile), general : Array(BatchNote) do
        include JSON::Serializable
      end

      # `task` is written as null when there is none, so "nothing to do" reads the same for every caller. `batch`
      # is there when the task came with others: `task` is then the first of them.
      @[JSON::Serializable::Options(emit_nulls: true)]
      record Work, task : TaskInfo?, message : String, batch : Batch? = nil do
        include JSON::Serializable
      end

      record Done, ok : Bool, message : String do
        include JSON::Serializable
      end
    end
  end
end
