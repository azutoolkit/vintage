module Vintage
  struct Setup::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    # What exists so far. Counts only: this page is reachable without signing in.
    record Progress, app_slug : String?, organizations : Int64, synced : Int64, repositories : Int64, members : Int64

    PERMISSIONS = [
      {"name" => "Read and write repository contents", "why" => "Mirror the code, push tested merges and its own vintage/* branches"},
      {"name" => "Write workflow files", "why" => "Land a change that edits .github/workflows, which GitHub refuses from an app without it"},
      {"name" => "Read checks and commit statuses", "why" => "Know when CI passed on a speculative merge and on the default branch"},
      {"name" => "Write commit statuses", "why" => "Show the review state on a commit"},
      {"name" => "Read and write pull requests", "why" => "Mirror a review as a pull request, where a repository asks for it"},
      {"name" => "Read organization members and teams", "why" => "Know who can approve what"},
      {"name" => "Receive webhooks", "why" => "Hear about pushes, checks and membership changes as they happen"},
    ]

    def initialize(@shell : Shell::Data, @progress : Progress, @messages : Hash(String, String),
                   @open : Bool, @code_required : Bool)
    end

    def render_html : String
      progress = @progress
      view data: Shell.with(@shell, {
        "messages"      => @messages,
        "open"          => @open,
        "code_required" => @code_required,
        "code_name"     => Setup::Access::CODE,
        "app_slug"      => progress.app_slug,
        "install_url"   => progress.app_slug.try { |slug| GitHub::Manifest.install_url(slug) },
        "organizations" => progress.organizations,
        "synced"        => progress.synced,
        "repositories"  => progress.repositories,
        "members"       => progress.members,
        "permissions"   => PERMISSIONS,
        "reachable"     => GitHub::Manifest.reachable?,
        "app_url"       => GitHub::Manifest.app_url,
      })
    end
  end
end
