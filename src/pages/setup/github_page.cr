module Vintage
  struct Setup::GithubPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@owner : String, @state : String?)
    end

    def render_html : String
      return "" unless state = @state
      owner = @owner.presence
      view data: {
        "owner"    => owner,
        "action"   => GitHub::Manifest.create_url(owner, state),
        "manifest" => GitHub::Manifest.document(Setup::GithubPage.app_name(owner)),
      }
    end

    # GitHub App names are unique across GitHub and at most 34 characters; the owner can change it on GitHub.
    def self.app_name(owner : String?) : String
      (owner ? "Vintage for #{owner}" : "Vintage review")[0, 34]
    end
  end
end
