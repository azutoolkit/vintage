module Vintage
  struct Account::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@user : User?, @shell : Shell::Data)
    end

    def render_html : String
      return "" unless user = @user
      view data: Shell.with(@shell, {
        "email"  => user.email,
        "login"  => user.login,
        "name"   => user.name,
        "github" => !user.github_id.nil?,
      })
    end
  end
end
