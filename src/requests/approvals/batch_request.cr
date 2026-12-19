module Vintage
  struct Approvals::BatchRequest
    include Azu::Request

    # The reviews on screen when the button was pressed, as `number:revision` pairs separated by commas.
    getter reviews : String = ""

    validate reviews, size: 1..4000
  end
end
