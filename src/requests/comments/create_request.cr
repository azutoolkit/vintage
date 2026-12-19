module Vintage
  struct Comments::CreateRequest
    include Azu::Request

    getter body : String = ""
    # `instruct` hands the reply to the review's agent as work to do.
    getter mode : String = ""

    validate body, max_bytes: 40_000
    validate mode, size: 0..12
  end
end
