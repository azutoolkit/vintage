module Vintage
  struct Drafts::UpdateRequest
    include Azu::Request

    getter body : String = ""

    validate body, max_bytes: 40_000
  end
end
