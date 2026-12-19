module Vintage
  struct Inbox::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repositories : Int64)
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "repository_count" => @repositories,
        "suspended"        => @organization.state == Organization::SUSPENDED,
      })
    end
  end
end
