module Vintage
  struct Landing::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @repositories : Array(Repository))
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "repositories" => @repositories.map { |repository|
          {"full_name" => repository.full_name, "branch" => repository.default_branch,
           "landing" => repository.landing_enabled, "archived" => repository.archived}
        },
      })
    end
  end
end
