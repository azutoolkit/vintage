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
    # - workflows (write): push a landing commit that changes a file in .github/workflows, which GitHub refuses
    #   from an app without it
    # - pull requests (write): mirror a review as a pull request, and read the ones opened on GitHub
    # - members (read, organization): members and teams, who decide what a person may review and approve
    module Manifest
      PERMISSIONS = {"contents" => "write", "metadata" => "read", "checks" => "read", "statuses" => "write",
                     "workflows" => "write", "pull_requests" => "write", "members" => "read"}
      # `installation` and `installation_repositories` are sent to every app and cannot be listed here.
      EVENTS = %w[check_run check_suite status push pull_request repository membership organization team]

      def self.app_url : String
        Address.base
      end

      # Whether GitHub can deliver webhooks to `APP_URL`: not to this computer's own name, a private network
      # address, or a host name without a public suffix. Where it cannot, the worker asks GitHub instead
      # (`GitHub::Poll`) and the app is created without a webhook.
      def self.reachable?(url : String = app_url) : Bool
        host = URI.parse(url).hostname.try(&.downcase) || return false
        return false if host == "localhost" || host == "::1" || !host.includes?('.') && !host.includes?(':')
        return false if host.ends_with?(".localhost") || host.ends_with?(".local") || host.ends_with?(".internal") || host.ends_with?(".test")
        return false if host.starts_with?("fc") && host.includes?(':') || host.starts_with?("fd") && host.includes?(':') || host.starts_with?("fe80:")
        if match = host.match(/\A(\d{1,3})\.(\d{1,3})\.\d{1,3}\.\d{1,3}\z/)
          first = match[1].to_i
          second = match[2].to_i
          return false if first.in?(0, 10, 127) || first == 192 && second == 168 || first == 172 && second.in?(16..31) || first == 169 && second == 254
        end
        true
      rescue URI::Error
        false
      end

      def self.document(name : String) : String
        webhook = reachable?
        JSON.build do |json|
          json.object do
            json.field "name", name
            json.field "url", app_url
            # GitHub refuses a manifest that names a webhook address it cannot reach, switched off or not.
            json.field "hook_attributes", {"url" => "#{app_url}/webhooks/github", "active" => true} if webhook
            json.field "redirect_url", "#{app_url}/setup/github/callback"
            json.field "callback_urls", ["#{app_url}/auth/github/callback"]
            json.field "setup_url", "#{app_url}/setup/installed"
            json.field "setup_on_update", true
            json.field "public", false
            json.field "default_permissions", PERMISSIONS
            # GitHub takes events only with a webhook.
            json.field "default_events", EVENTS if webhook
          end
        end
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
