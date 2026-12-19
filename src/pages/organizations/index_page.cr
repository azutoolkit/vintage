module Vintage
  struct Organizations::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    record Entry, organization : Organization, repositories : Int64, members : Int64

    def initialize(@shell : Shell::Data, @entries : Array(Entry), @github_account : Bool, @redirecting : Bool = false)
    end

    def render_html : String
      return "" if @redirecting
      view data: Shell.with(@shell, {
        "organizations"  => @entries.map { |entry| row(entry) },
        "github_account" => @github_account,
      })
    end

    private def row(entry : Entry) : Hash(String, String)
      organization = entry.organization
      status, tone = status(organization)
      {
        "name"    => organization.login,
        "slug"    => organization.slug,
        "initial" => organization.initial,
        "meta"    => "#{count(entry.repositories, "repository", "repositories")} · #{count(entry.members, "member", "members")}",
        "status"  => status,
        "tone"    => tone,
      }
    end

    private def status(organization : Organization) : {String, String}
      if organization.state == Organization::SUSPENDED
        {"Suspended on GitHub", "t-hi"}
      elsif organization.synced_at.nil?
        {"First sync running", "t-med"}
      else
        {"", ""}
      end
    end

    private def count(number : Int64, one : String, many : String) : String
      "#{number} #{number == 1 ? one : many}"
    end
  end
end
