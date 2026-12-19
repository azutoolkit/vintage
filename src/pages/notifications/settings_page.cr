module Vintage
  struct Notifications::SettingsPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    # `error` is the last failed post, for owners only. The address itself is never given to the page.
    def initialize(@shell : Shell::Data, @organization : Organization, @slack : Bool, @error : String?, @admin : Bool,
                   @messages : Hash(String, String))
    end

    def render_html : String
      base = "/#{@organization.slug}/settings/notifications/slack"
      view data: Shell.with(@shell, {
        "slack"    => @slack,
        "error"    => @error || "",
        "admin"    => @admin,
        "messages" => @messages,
        "save"     => base,
        "test"     => "#{base}/test",
        "remove"   => "#{base}/remove",
      })
    end
  end
end
