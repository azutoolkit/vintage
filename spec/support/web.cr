require "azu/testing"

# One client for the whole run: a handler instance can be in one chain only, and `Vintage.handlers` builds
# the chain the server uses. `Web.client` hands it back with an empty cookie jar and a fresh CSRF token.
module Web
  CLIENT = Azu::Testing::Client.new(Azu::App.default, Vintage.handlers)
  HTML   = {"Accept" => "text/html"}

  def self.client : Azu::Testing::Client
    CLIENT.cookies.clear
    CLIENT.with_csrf
    CLIENT
  end

  # A page request by a signed-out visitor.
  def self.html(path : String) : Azu::Testing::Response
    client.get path, headers: HTML
  end

  # The client, signed in as `user` through the sign-in form.
  def self.signed_in_as(user : User) : Azu::Testing::Client
    signed_in = client
    response = signed_in.post "/login", headers: HTML, form: {"email" => user.email, "password" => Fixtures::PASSWORD}
    raise "sign-in failed for #{user.email}: #{response.status_code} to #{response.location}" unless response.location != "/login" && response.status_code == 303
    signed_in
  end

  def self.get(client : Azu::Testing::Client, path : String) : Azu::Testing::Response
    client.get path, headers: HTML
  end

  # A form post. Rendering a page hands the browser a new CSRF token, as a form would carry it; the client
  # fetches the current one first.
  def self.post(client : Azu::Testing::Client, path : String, form = {} of String => String) : Azu::Testing::Response
    client.with_csrf
    client.post path, headers: HTML, form: form
  end

  # A form post written out by hand, for a field sent more than once (checkboxes of one name).
  def self.post_fields(client : Azu::Testing::Client, path : String, body : String) : Azu::Testing::Response
    client.with_csrf
    client.post path, headers: HTML.merge({"Content-Type" => "application/x-www-form-urlencoded"}), body: body
  end

  # What an agent sends: its token, and JSON when there is a body.
  def self.agent(token : String?, extra = {} of String => String) : Hash(String, String)
    headers = {"Accept" => "application/json"}.merge(extra)
    headers["Authorization"] = "Bearer #{token}" if token
    headers
  end
end
