module Vintage
  struct Account::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@user : User?, @csrf_tag : String)
    end

    # Empty for a visitor who is not signed in: the endpoint redirects them.
    def render_html : String
      return "" unless user = @user
      view data: {
        "email"    => user.email,
        "csrf_tag" => @csrf_tag,
        "viewer"   => {"name" => user.email, "initials" => user.email[0, 2].upcase},
      }
    end
  end
end
