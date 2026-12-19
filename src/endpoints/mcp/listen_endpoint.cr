module Vintage
  # A client may ask for a stream of messages from the server with GET. Vintage has none to send: an agent
  # asks for its work (`vintage_wait_for_work`), so this answers 405 as the protocol provides for.
  struct Mcp::ListenEndpoint
    include Azu::Endpoint(Azu::Request, Azu::Response::Empty)

    get "/mcp"

    def call : Azu::Response::Empty
      status 405
      header "Allow", "POST"
      Azu::Response::Empty.new
    end
  end
end
