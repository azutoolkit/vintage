module Vintage
  module Api
    struct ClaimInput
      include JSON::Serializable

      @[Azu::Doc("The claim, under 300 characters.")]
      getter text : String
      @[Azu::Doc("The file the claim is about.")]
      getter path : String? = nil
      @[Azu::Doc("The line of the new code it points at.")]
      getter line : Int32? = nil

      # In a form body a claim is its JSON text.
      def self.from_www_form(value : String) : self
        from_json(value)
      end

      def to_www_form(form : URI::Params::Builder, name : String) : Nil
        form.add(name, to_json)
      end
    end

    # A review's number as JSON: `12` or `"12"` or `"V-12"`. An agent may send either; `AgentAccess#number_param`
    # reads the path, which is what counts.
    module ReviewNumber
      def self.from_json(pull : JSON::PullParser) : String
        pull.kind.int? ? pull.read_int.to_s : pull.read_string
      end

      def self.to_json(value : String, json : JSON::Builder) : Nil
        json.string(value)
      end
    end

    # The review in the path (`/api/v1/reviews/:number`). Declared so that the MCP tools describe it.
    struct ReviewRequest
      include Azu::Request

      @[Azu::Doc("The review's number: 12, or V-12.")]
      @[JSON::Field(converter: Vintage::Api::ReviewNumber)]
      getter number : String = ""
    end

    # Strict: a key it does not know (a misspelt `tests`) is refused, not dropped.
    struct ProofInput
      include JSON::Serializable
      include JSON::Serializable::Strict

      @[Azu::Doc("`fix` or `refactor`.")]
      getter kind : String = ""
      @[Azu::Doc("For a fix: paths of test files the change adds or changes, at most 20.")]
      getter tests : Array(String) = [] of String

      # In a form body the proof is its JSON text.
      def self.from_www_form(value : String) : self
        from_json(value)
      end

      def to_www_form(form : URI::Params::Builder, name : String) : Nil
        form.add(name, to_json)
      end
    end

    # A new review, or with `review` a new revision of one.
    struct SubmitRequest
      include Azu::Request

      @[Azu::Doc("`owner/name`. Required for a new review.")]
      getter repository : String = ""
      @[Azu::Doc("The pushed branch name, or a full 40-character commit id. For a new revision it may be left out when the review follows a branch.")]
      getter head : String = ""
      @[Azu::Doc("One line, under 200 characters. Required for a new review. With `review`: the new title, when the change is no longer what the old one says.")]
      getter title : String = ""
      @[Azu::Doc("What the change does, in two or three sentences a reviewer reads before the diff.")]
      getter intent : String = ""
      @[Azu::Doc("Why it is needed: the bug, the request, the measurement.")]
      getter why : String = ""
      @[Azu::Doc("The branch the change is for. Defaults to the repository's default branch.")]
      getter base : String = ""
      @[Azu::Doc("Statements about the change that a reviewer can check, at most 12. With `review`: the whole new list, which replaces the old one.")]
      getter claims : Array(ClaimInput) = [] of ClaimInput
      @[Azu::Doc("The number of a review you opened (V-12 is 12), to add a revision to it.")]
      getter review : Int32? = nil
      @[Azu::Doc("Task ids from `vintage_wait_for_work` that this revision answers. Needs `review`.")]
      getter answers : Array(Int64) = [] of Int64
      @[Azu::Doc("The id of a batch from `vintage_wait_for_work` that this revision answers: every comment of it at once. Needs `review`.")]
      getter batch : Int64? = nil
      # Missing: the review keeps what it said about its proof. Null: no proof any more.
      @[Azu::Doc("How the change proves itself; Vintage then runs the repository's CI to check it. A fix: `{\"kind\": \"fix\", \"tests\": [...]}` names the test files this change adds or changes that show the bug. CI must fail on the base branch with only those files and pass with the whole change. A refactor: `{\"kind\": \"refactor\"}` changes no test, and CI must pass with it. Every later revision is proved with it too; null stops proving. Leave it out to keep what the review says.")]
      @[JSON::Field(presence: true)]
      getter proof : ProofInput? = nil
      @[JSON::Field(ignore: true)]
      getter? proof_present : Bool = false

      validate repository, size: 0..200
      validate head, size: 0..255
      validate title, size: 0..400
      validate intent, max_bytes: 40_000
      validate why, max_bytes: 40_000
      validate base, size: 0..255
    end

    struct WorkRequest
      include Azu::Request

      @[Azu::Doc("How long to wait for work, in seconds, 0 to 50. Default 20.")]
      getter wait : Int32 = 20

      validate wait, gte: 0, lte: 50
    end

    struct ProgressRequest
      include Azu::Request

      # The task in the path (`/api/v1/tasks/:id/progress`), declared so that the MCP tool describes it.
      @[Azu::Doc("The task id from `vintage_wait_for_work`.")]
      getter id : Int64 = 0
      @[Azu::Doc("What you are doing, under 300 characters.")]
      getter message : String = ""
      @[Azu::Doc("True to give the task back as not done; the message is then the reason.")]
      getter failed : Bool = false

      validate message, size: 1..2000
    end

    struct DeleteCommentRequest
      include Azu::Request

      # The comment in the path (`/api/v1/comments/:id/delete`), declared so that the MCP tool describes it.
      @[Azu::Doc("The comment id.")]
      getter id : Int64 = 0
    end

    struct ReplyRequest
      include Azu::Request

      # The thread in the path (`/api/v1/threads/:id/replies`), declared so that the MCP tool describes it.
      @[Azu::Doc("The thread id.")]
      getter id : Int64 = 0
      @[Azu::Doc("The reply, plain text, under 10,000 characters.")]
      getter body : String = ""
      @[Azu::Doc("True when this reply is the whole answer to the instruction you hold in this thread.")]
      getter finish_task : Bool = false

      validate body, max_bytes: 40_000
    end

    # A code search (`/api/v1/search`).
    struct SearchRequest
      include Azu::Request

      @[Azu::Doc("The text to find, 2 to 200 characters on one line. Found as written unless `regex` is true.")]
      getter query : String = ""
      @[Azu::Doc("`owner/name`: search only this repository. Left out, every repository you were given is searched.")]
      getter repository : String = ""
      @[Azu::Doc("A glob that keeps the search to matching paths, such as `src/**/*.rb`.")]
      getter path : String = ""
      @[Azu::Doc("A review's number (V-12 is 12): search its repository as the review's latest revision leaves it, not the default branch.")]
      getter review : Int32? = nil
      @[Azu::Doc("Read `query` as an extended regular expression.")]
      getter regex : Bool = false
      @[Azu::Doc("Match upper and lower case exactly. Off, case is ignored.")]
      getter match_case : Bool = false
      @[Azu::Doc("Match whole words only.")]
      getter word : Bool = false

      validate query, size: 0..1000
      validate repository, size: 0..200
      validate path, size: 0..400
    end

    # The diff of a review (`/api/v1/reviews/:number/diff`).
    struct DiffRequest
      include Azu::Request

      @[Azu::Doc("The review's number: 12, or V-12.")]
      @[JSON::Field(converter: Vintage::Api::ReviewNumber)]
      getter number : String = ""
      @[Azu::Doc("Only this file, by its path in the new code. Use it for files a long diff left out (`left_out`).")]
      getter path : String = ""

      validate path, size: 0..1000
    end

    # What keeps a review from merging (`/api/v1/reviews/:number/conflicts`).
    struct ConflictsRequest
      include Azu::Request

      @[Azu::Doc("The review's number: 12, or V-12.")]
      @[JSON::Field(converter: Vintage::Api::ReviewNumber)]
      getter number : String = ""
    end

    # A thread on a review the agent was asked to review (`/api/v1/reviews/:number/threads`).
    struct ThreadRequest
      include Azu::Request

      @[Azu::Doc("The review's number: 12, or V-12.")]
      @[JSON::Field(converter: Vintage::Api::ReviewNumber)]
      getter number : String = ""
      @[Azu::Doc("What should change and why, plain text, under 10,000 characters.")]
      getter body : String = ""
      @[Azu::Doc("The file, as `vintage_get_review_diff` names it. Leave `path` and `line` out for a thread about the whole change.")]
      getter path : String? = nil
      @[Azu::Doc("The line's number on `side`: `new` for the line in the new code, `old` for a removed line.")]
      getter line : Int32? = nil
      @[Azu::Doc("`new` (default) or `old`.")]
      getter side : String = "new"

      validate body, max_bytes: 40_000
      validate side, size: 0..10
    end

    # A reviewer agent's verdict (`/api/v1/reviews/:number/verdict`).
    struct VerdictRequest
      include Azu::Request

      @[Azu::Doc("The review's number: 12, or V-12.")]
      @[JSON::Field(converter: Vintage::Api::ReviewNumber)]
      getter number : String = ""
      @[Azu::Doc("`approve` (it does what it says and you found nothing to change), `changes` (your threads say what must change) or `comment` (neither).")]
      getter verdict : String = ""
      @[Azu::Doc("What you checked and what you found, in a few sentences, under 2,000 characters.")]
      getter summary : String = ""
      @[Azu::Doc("The `head_sha` of the diff you read, at least 7 characters. Refused when the review has moved on since.")]
      getter head : String = ""
      @[Azu::Doc("The task id from `vintage_wait_for_work`. Optional: the review task you hold on this review.")]
      getter task : Int64? = nil

      validate verdict, size: 1..20
      validate summary, max_bytes: 16_000
      validate head, size: 0..64
    end
  end
end
