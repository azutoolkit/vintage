require "azu/testing"

# One in-process client for the whole run: the app's handler instances (the CSRF handler is a singleton) can be in
# one chain only. Each call starts with empty cookies, so an example never sees another's session.
module Web
  CLIENT = Azu::Testing::Client.new(Azu::App.default, Vintage.handlers)

  def self.client : Azu::Testing::Client
    CLIENT.cookies.clear
    CLIENT
  end

  def self.html(path : String) : Azu::Testing::Response
    client.get path, headers: {"Accept" => "text/html"}
  end
end
