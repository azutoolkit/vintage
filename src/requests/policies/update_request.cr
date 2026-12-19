module Vintage
  struct Policies::UpdateRequest
    include Azu::Request

    # The whole policy as YAML. Blank goes back to the built-in default.
    getter policy : String = ""

    validate policy, max_bytes: 40_000
  end
end
