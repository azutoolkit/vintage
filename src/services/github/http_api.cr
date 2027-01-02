require "http/client"
require "uri"
require "./api"
require "./app_jwt"

module Vintage
  module GitHub
    # GitHub's REST API over HTTPS. One request per call, no state; pages are followed to the end.
    class HttpApi < Api
      PER_PAGE  = 100
      MAX_PAGES = 100 # 10 000 rows: a guard against a loop, far above any real organization
      TIMEOUT   = 15.seconds

      def initialize(@base : String = API_URL)
      end

      def convert_manifest(code : String) : AppRegistration
        data = request("POST", "/app-manifests/#{URI.encode_path_segment(code)}/conversions", nil)
        AppRegistration.new(
          id: data["id"].as_i64, slug: data["slug"].as_s, name: data["name"].as_s,
          client_id: data["client_id"].as_s, client_secret: data["client_secret"].as_s,
          webhook_secret: data["webhook_secret"].as_s? || "", pem: data["pem"].as_s,
          html_url: data["html_url"].as_s, owner: data.dig?("owner", "login").try(&.as_s?) || "")
      end

      def installation(app : AppIdentity, installation_id : Int64) : Installation
        data = request("GET", "/app/installations/#{installation_id}", app_token(app))
        Installation.new(id: data["id"].as_i64, account: account(data["account"]),
          suspended: !data["suspended_at"]?.try(&.as_s?).nil?)
      end

      def installation_token(app : AppIdentity, installation_id : Int64) : InstallationToken
        data = request("POST", "/app/installations/#{installation_id}/access_tokens", app_token(app))
        InstallationToken.new(token: data["token"].as_s, expires_at: Time.parse_rfc3339(data["expires_at"].as_s))
      end

      def repositories(token : String) : Array(Repository)
        pages("/installation/repositories", token, "repositories").map do |row|
          Repository.new(id: row["id"].as_i64, name: row["name"].as_s, full_name: row["full_name"].as_s,
            default_branch: row["default_branch"]?.try(&.as_s?) || "main", private: row["private"].as_bool,
            archived: row["archived"]?.try(&.as_bool?) || false)
        end
      end

      def members(token : String, org : String) : Array(Member)
        path = "/orgs/#{URI.encode_path_segment(org)}/members"
        admins = pages("#{path}?role=admin", token).map { |row| member(row, admin: true) }
        admin_ids = admins.map(&.id).to_set
        admins + pages("#{path}?role=member", token).map { |row| member(row) }.reject { |m| admin_ids.includes?(m.id) }
      end

      def teams(token : String, org : String) : Array(Team)
        pages("/orgs/#{URI.encode_path_segment(org)}/teams", token).map do |row|
          Team.new(id: row["id"].as_i64, slug: row["slug"].as_s, name: row["name"].as_s)
        end
      end

      def team_members(token : String, org : String, team_slug : String) : Array(Member)
        path = "/orgs/#{URI.encode_path_segment(org)}/teams/#{URI.encode_path_segment(team_slug)}/members"
        pages(path, token).map { |row| member(row) }
      end

      def permission(token : String, full_name : String, login : String) : Permission
        owner, _, name = full_name.partition('/')
        path = "/repos/#{URI.encode_path_segment(owner)}/#{URI.encode_path_segment(name)}" \
               "/collaborators/#{URI.encode_path_segment(login)}/permission"
        data = request("GET", path, token)
        Permission.from_github(data.dig?("user", "role_name").try(&.as_s?) || data["permission"].as_s)
      rescue ex : Error
        raise ex unless ex.not_found? # not a collaborator
        Permission::None
      end

      def create_pull(token : String, full_name : String, title : String, head : String, base : String, body : String) : PullRequest
        data = request("POST", "#{repo(full_name)}/pulls", token, {title: title, head: head, base: base, body: body}.to_json)
        PullRequest.from_json(data)
      end

      def update_pull(token : String, full_name : String, number : Int32, title : String? = nil, body : String? = nil, state : String? = nil) : PullRequest
        changes = {} of String => String
        title.try { |value| changes["title"] = value }
        body.try { |value| changes["body"] = value }
        state.try { |value| changes["state"] = value }
        PullRequest.from_json(request("PATCH", "#{repo(full_name)}/pulls/#{number}", token, changes.to_json))
      end

      def pull(token : String, full_name : String, number : Int32) : PullRequest
        PullRequest.from_json(request("GET", "#{repo(full_name)}/pulls/#{number}", token))
      end

      def open_pulls(token : String, full_name : String) : Array(PullRequest)
        pages("#{repo(full_name)}/pulls?state=open", token).map { |row| PullRequest.from_json(row) }
      end

      def comment(token : String, full_name : String, number : Int32, body : String) : Nil
        request("POST", "#{repo(full_name)}/issues/#{number}/comments", token, {body: body}.to_json)
      end

      def set_status(token : String, full_name : String, sha : String, state : String, description : String, target_url : String, context : String) : Nil
        body = {state: state, description: description, target_url: target_url, context: context}.to_json
        request("POST", "#{repo(full_name)}/statuses/#{URI.encode_path_segment(sha)}", token, body)
      end

      def commit_checks(token : String, full_name : String, sha : String) : Array(CommitCheck)
        commit = "#{repo(full_name)}/commits/#{URI.encode_path_segment(sha)}"
        runs = pages("#{commit}/check-runs", token, "check_runs").map do |run|
          finished = run["status"]?.try(&.as_s?) == "completed"
          conclusion = run["conclusion"]?.try(&.as_s?) || ""
          state = finished ? (conclusion.in?("success", "neutral", "skipped") ? "passed" : "failed") : "pending"
          CommitCheck.new(run["name"].as_s, state, state == "failed" ? "GitHub reported: #{conclusion}" : nil,
            FinishedRun.from_json(run))
        end
        statuses = request("GET", "#{commit}/status", token)["statuses"]?.try(&.as_a?) || [] of JSON::Any
        runs + statuses.map do |status|
          state = {"success" => "passed", "pending" => "pending"}.fetch(status["state"]?.try(&.as_s?) || "", "failed")
          CommitCheck.new(status["context"].as_s, state, status["description"]?.try(&.as_s?))
        end
      end

      def required_checks(token : String, full_name : String, branch : String) : Array(String)
        name = URI.encode_path_segment(branch)
        protection = unless_missing { request("GET", "#{repo(full_name)}/branches/#{name}", token) }
        guarded = protection.try(&.dig?("protection", "required_status_checks", "contexts")).try(&.as_a?) || [] of JSON::Any
        rules = unless_missing { pages("#{repo(full_name)}/rules/branches/#{name}", token) } || [] of JSON::Any
        ruled = rules.select { |rule| rule["type"]?.try(&.as_s?) == "required_status_checks" }.flat_map do |rule|
          listed = rule.dig?("parameters", "required_status_checks").try(&.as_a?) || [] of JSON::Any
          listed.compact_map { |check| check["context"]? }
        end
        (guarded + ruled).compact_map(&.as_s?).map(&.strip).reject(&.empty?).uniq!
      end

      # Nil where there is nothing to read: an empty repository has no branch, and GitHub answers 403 about rulesets
      # on a plan without them.
      private def unless_missing(&)
        yield
      rescue ex : Error
        raise ex unless ex.http_status.in?(403, 404)
        nil
      end

      private def repo(full_name : String) : String
        owner, _, name = full_name.partition('/')
        "/repos/#{URI.encode_path_segment(owner)}/#{URI.encode_path_segment(name)}"
      end

      private def app_token(app : AppIdentity) : String
        AppJwt.token(app.id, app.private_key)
      end

      private def account(data : JSON::Any) : Account
        Account.new(id: data["id"].as_i64, login: data["login"].as_s, type: data["type"]?.try(&.as_s?) || "User",
          avatar_url: data["avatar_url"]?.try(&.as_s?))
      end

      private def member(row : JSON::Any, admin : Bool = false) : Member
        Member.new(id: row["id"].as_i64, login: row["login"].as_s, avatar_url: row["avatar_url"]?.try(&.as_s?),
          admin: admin)
      end

      # Every row of a paged listing. *key* names the array inside an object answer (`/installation/repositories`).
      private def pages(path : String, token : String, key : String? = nil) : Array(JSON::Any)
        rows = [] of JSON::Any
        joiner = path.includes?('?') ? '&' : '?'
        (1..MAX_PAGES).each do |page|
          data = request("GET", "#{path}#{joiner}per_page=#{PER_PAGE}&page=#{page}", token)
          batch = (key ? data[key] : data).as_a
          rows.concat(batch)
          break if batch.size < PER_PAGE
        end
        rows
      end

      private def request(method : String, path : String, token : String?, body : String? = nil) : JSON::Any
        headers = HTTP::Headers{
          "Accept"               => "application/vnd.github+json",
          "X-GitHub-Api-Version" => "2022-11-28",
          "User-Agent"           => "vintage",
        }
        headers["Authorization"] = "Bearer #{token}" if token
        uri = URI.parse(@base + path)
        client = HTTP::Client.new(uri)
        client.connect_timeout = TIMEOUT
        client.read_timeout = TIMEOUT
        headers["Content-Type"] = "application/json" if body
        response = client.exec(method, uri.request_target, headers, body)
        # The path only: a token is never in it, and GitHub's message never repeats one.
        raise Error.new(response.status_code, "GitHub answered #{response.status_code} to #{method} #{uri.path}: #{message(response.body)}") unless response.success?
        response.body.empty? ? JSON::Any.new(nil) : JSON.parse(response.body)
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error
        raise Error.new(0, "GitHub could not be reached for #{method} #{path.partition('?')[0]}: #{ex.message}")
      rescue ex : JSON::ParseException
        raise Error.new(0, "GitHub's answer to #{method} #{path.partition('?')[0]} was not JSON")
      ensure
        client.try(&.close)
      end

      private def message(body : String) : String
        JSON.parse(body)["message"]?.try(&.as_s?) || "no message"
      rescue JSON::ParseException | KeyError | TypeCastError
        "no message"
      end
    end
  end
end
