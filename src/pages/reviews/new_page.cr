module Vintage
  struct Reviews::NewPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repositories : Array(Repository),
                   @filled : Reviews::NewRequest, @messages : Hash(String, String))
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "messages"     => @messages,
        "repositories" => @repositories.map { |repository|
          {"name" => repository.name, "full_name" => repository.full_name, "default_branch" => repository.default_branch,
           "selected" => repository.name == @filled.repository}
        },
        "filled" => {"head" => @filled.head, "base" => @filled.base, "title" => @filled.title},
      })
    end
  end
end
