module Vintage
  # The MCP endpoint: one JSON-RPC message in, one JSON answer out. See `Vintage::Mcp::Server`.
  struct Mcp::CallEndpoint
    include Azu::Endpoint(Azu::Request, Mcp::Answer)
    include AgentAccess

    post "/mcp"

    def call : Mcp::Answer
      agent = agent!
      unless body = read_body
        status 413
        return Mcp::Answer.new("")
      end
      reply = Mcp::Server.new(agent).handle(body, header["MCP-Protocol-Version"]?)
      status reply.status
      content_type "application/json" unless reply.body.empty?
      header "Cache-Control", "no-store"
      Mcp::Answer.new(reply.body)
    end

    private def read_body : String?
      declared = header["Content-Length"]?.try(&.to_i64?)
      return if declared && declared > Mcp::MAX_BODY
      return "" unless io = context.request.body
      body = IO::Sized.new(io, Mcp::MAX_BODY + 1).gets_to_end
      body.bytesize > Mcp::MAX_BODY ? nil : body
    end
  end
end
