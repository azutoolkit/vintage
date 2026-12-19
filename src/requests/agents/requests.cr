module Vintage
  module Agents
    struct IndexRequest
      include Azu::Request

      # The agent whose details are open, `new` for the form of a new one.
      getter agent : String = ""
      getter live : String = ""

      validate agent, size: 0..40
      validate live, size: 0..1
    end

    # A new agent, or new settings for one. `scope` is `all` or `some`; for `some` the form also carries one
    # `repositories` field per ticked repository, which the endpoint reads (see `AgentLookup#chosen`).
    struct SaveRequest
      include Azu::Request

      getter name : String = ""
      getter supervisor : String = ""
      getter scope : String = "all"

      validate name, size: 0..60
      validate supervisor, size: 1..60
      validate scope, size: 0..8
    end
  end
end
