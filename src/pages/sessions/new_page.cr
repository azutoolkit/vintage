module Vintage
  struct Sessions::NewPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@csrf_tag : String, @messages : Hash(String, String), @local_accounts : Bool, @github_ready : Bool)
    end

    def render_html : String
      view data: {"csrf_tag" => @csrf_tag, "messages" => @messages, "local_accounts" => @local_accounts,
                  "github_ready" => @github_ready}
    end
  end
end
