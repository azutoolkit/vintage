require "json"

module Vintage
  # Everything Vintage asks GitHub's REST API. People, teams, repositories and installations come from here;
  # code never does: code is read from the Git mirror (`Vintage::Git::Mirror`).
  module GitHub
    WEB_URL = ENV.fetch("GITHUB_URL", "https://github.com").rstrip('/')
    API_URL = ENV.fetch("GITHUB_API_URL", "https://api.github.com").rstrip('/')

    # A call GitHub refused or could not answer. `http_status` 0 means the request never got an answer.
    # (Not named `status`: Azu's error logger reads an exception with a `status` as one of its own HTTP errors.)
    class Error < Exception
      getter http_status : Int32

      def initialize(@http_status : Int32, message : String)
        super(message)
      end

      def not_found? : Bool
        http_status == 404
      end
    end

    # What GitHub hands back once when an app is created from a manifest.
    record AppRegistration, id : Int64, slug : String, name : String, client_id : String, client_secret : String,
      webhook_secret : String, pem : String, html_url : String, owner : String

    # The app's identity for calls made as the app itself.
    record AppIdentity, id : String, private_key : String

    record Account, id : Int64, login : String, type : String, avatar_url : String? do
      def organization? : Bool
        type == "Organization"
      end
    end

    record Installation, id : Int64, account : Account, suspended : Bool
    record InstallationToken, token : String, expires_at : Time
    record Repository, id : Int64, name : String, full_name : String, default_branch : String, private : Bool,
      archived : Bool
    record Member, id : Int64, login : String, avatar_url : String?, admin : Bool = false
    record Team, id : Int64, slug : String, name : String

    # A pull request as GitHub describes it, in its API answers and in its `pull_request` webhook.
    record PullRequest, number : Int32, state : String, merged : Bool, draft : Bool, title : String, body : String,
      head_ref : String, head_sha : String, head_repository : String?, base_ref : String, author : String,
      html_url : String do
      def self.from_json(data : JSON::Any) : PullRequest
        new(
          number: data["number"].as_i, state: data["state"].as_s,
          merged: data["merged"]?.try(&.as_bool?) || !data["merged_at"]?.try(&.as_s?).nil?,
          draft: data["draft"]?.try(&.as_bool?) || false,
          title: data["title"].as_s, body: data["body"]?.try(&.as_s?) || "",
          head_ref: data.dig("head", "ref").as_s, head_sha: data.dig("head", "sha").as_s,
          head_repository: data.dig?("head", "repo", "full_name").try(&.as_s?),
          base_ref: data.dig("base", "ref").as_s, author: data.dig?("user", "login").try(&.as_s?) || "ghost",
          html_url: data["html_url"]?.try(&.as_s?) || "")
      end

      def open? : Bool
        state == "open"
      end
    end

    # What CI says about one commit: a check run or a commit status, in Vintage's words
    # (`passed`, `failed`, `pending`). `run` is the check run itself once it finished; a commit status has none.
    record CommitCheck, name : String, state : String, summary : String? = nil, run : FinishedRun? = nil

    # A check run that finished, as GitHub's API answers and its `check_run` webhook describe it.
    record FinishedRun, id : Int64, suite_id : Int64?, name : String, conclusion : String, started_at : Time,
      finished_at : Time do
      # Nil for a run that is still going on, or one without the times to measure it by.
      def self.from_json(data : JSON::Any) : FinishedRun?
        return unless data["status"]?.try(&.as_s?) == "completed"
        id = data["id"]?.try(&.as_i64?)
        name = data["name"]?.try(&.as_s?)
        conclusion = data["conclusion"]?.try(&.as_s?)
        started_at = time(data["started_at"]?)
        finished_at = time(data["completed_at"]?)
        return unless id && name && conclusion && started_at && finished_at
        new(id, data.dig?("check_suite", "id").try(&.as_i64?), name, conclusion, started_at, finished_at)
      end

      private def self.time(value : JSON::Any?) : Time?
        value.try(&.as_s?).try { |text| Time.parse_rfc3339(text).to_utc }
      rescue Time::Format::Error
        nil
      end
    end

    enum Permission
      None
      Read
      Write
      Admin

      # GitHub's names: admin, maintain, write, triage, read, none.
      def self.from_github(name : String) : Permission
        case name
        when "admin"             then Admin
        when "maintain", "write" then Write
        when "triage", "read"    then Read
        else                          None
        end
      end

      def read? : Bool
        self >= Read
      end

      def write? : Bool
        self >= Write
      end
    end

    # The seam: `HttpApi` talks to GitHub, specs and the development seed install a fake.
    abstract class Api
      abstract def convert_manifest(code : String) : AppRegistration
      abstract def installation(app : AppIdentity, installation_id : Int64) : Installation
      abstract def installation_token(app : AppIdentity, installation_id : Int64) : InstallationToken
      abstract def repositories(token : String) : Array(Repository)
      # Members of an organization, admins marked.
      abstract def members(token : String, org : String) : Array(Member)
      abstract def teams(token : String, org : String) : Array(Team)
      abstract def team_members(token : String, org : String, team_slug : String) : Array(Member)
      # What `login` may do in the repository `full_name` (`owner/name`).
      abstract def permission(token : String, full_name : String, login : String) : Permission
      # Opens a pull request from the branch `head` into `base`.
      abstract def create_pull(token : String, full_name : String, title : String, head : String, base : String, body : String) : PullRequest
      # Changes what is given; `state` is `open` or `closed`.
      abstract def update_pull(token : String, full_name : String, number : Int32, title : String? = nil, body : String? = nil, state : String? = nil) : PullRequest
      abstract def pull(token : String, full_name : String, number : Int32) : PullRequest
      abstract def open_pulls(token : String, full_name : String) : Array(PullRequest)
      # A comment on a pull request (GitHub files it under the issue of the same number).
      abstract def comment(token : String, full_name : String, number : Int32, body : String) : Nil
      # A commit status: `state` is `pending`, `success`, `failure` or `error`.
      abstract def set_status(token : String, full_name : String, sha : String, state : String, description : String, target_url : String, context : String) : Nil
      # The names of the checks GitHub requires before `branch` may change: branch protection and rulesets together.
      abstract def required_checks(token : String, full_name : String, branch : String) : Array(String)
      # Every check run and commit status of a commit.
      abstract def commit_checks(token : String, full_name : String, sha : String) : Array(CommitCheck)
    end

    class_property api : Api { HttpApi.new }
  end
end
