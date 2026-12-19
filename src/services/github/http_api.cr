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

      private def request(method : String, path : String, token : String?) : JSON::Any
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
        response = client.exec(method, uri.request_target, headers)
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
