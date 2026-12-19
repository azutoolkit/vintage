module Vintage
  struct Approvals::CreateRequest
    include Azu::Request

    # The number of the revision the person read. An approval is refused when a newer one has arrived.
    getter revision : String = ""

    validate revision, size: 1..9
  end
end
