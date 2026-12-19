require "json"
require "uri"

module Vintage
  module GitHub
    # The GitHub App Vintage asks an administrator to create: GitHub's "app manifest" flow turns this document
    # into an app with one click, so nobody copies permissions by hand.
    #
    # What each permission is for:
    # - contents (write): fetch code into the mirror, push landing and bisect branches, move the default branch
    # - metadata (read): list the installation's repositories
    # - checks (read), statuses (write): read CI results on a landing branch, report Vintage's own state
    # - pull requests (write): mirror a review as a pull request, and read the ones opened on GitHub
    # - members (read, organization): members and teams, who decide what a person may review and approve
    module Manifest
      PERMISSIONS = {"contents" => "write", "metadata" => "read", "checks" => "read", "statuses" => "write",
                     "pull_requests" => "write", "members" => "read"}
      # `installation` and `installation_repositories` are sent to every app and cannot be listed here.
      EVENTS = %w[check_run check_suite status push pull_request repository membership organization team]

      def self.app_url : String
        ENV.fetch("APP_URL", "http://localhost:4000").rstrip('/')
      end

      def self.document(name : String) : String
        {
          "name"                => name,
          "url"                 => app_url,
          "hook_attributes"     => {"url" => "#{app_url}/webhooks/github", "active" => true},
          "redirect_url"        => "#{app_url}/setup/github/callback",
          "callback_urls"       => ["#{app_url}/auth/github/callback"],
          "setup_url"           => "#{app_url}/setup/installed",
          "setup_on_update"     => true,
          "public"              => false,
          "default_permissions" => PERMISSIONS,
          "default_events"      => EVENTS,
        }.to_json
      end

      # Where the browser posts the manifest: an organization's settings, or the signed-in person's own.
      def self.create_url(owner : String?, state : String) : String
        query = URI::Params.encode({"state" => state})
        if owner && !owner.empty?
          "#{WEB_URL}/organizations/#{URI.encode_path_segment(owner)}/settings/apps/new?#{query}"
        else
          "#{WEB_URL}/settings/apps/new?#{query}"
        end
      end

      def self.install_url(slug : String) : String
        "#{WEB_URL}/apps/#{URI.encode_path_segment(slug)}/installations/new"
      end

      # GitHub logins: letters, digits and single hyphens, up to 39 characters.
      def self.valid_login?(login : String) : Bool
        login.matches?(/\A[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\z/)
      end
    end
  end
end
