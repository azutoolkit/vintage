module Vintage
  # The body of an MCP answer: JSON the server already wrote, or nothing.
  struct Mcp::Answer
    include Azu::Response

    def initialize(@body : String)
    end

    def render
      @body
    end
  end
end
