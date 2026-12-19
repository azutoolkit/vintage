module Vintage
  struct Insights::IndexRequest
    include Azu::Request

    # 7, 30 or 90; anything else is read as 30.
    getter days : String = ""
    # A repository's name, to show only that one.
    getter repo : String = ""

    validate days, max_bytes: 4
    validate repo, max_bytes: 200
  end
end
