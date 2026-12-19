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
    end

    class_property api : Api { HttpApi.new }
  end
end
