module Vintage
  struct Organizations::IndexRequest
    include Azu::Request

    # "1" shows the list even to a member of a single organization.
    getter all : String = ""

    validate all, max_bytes: 4
  end
end
