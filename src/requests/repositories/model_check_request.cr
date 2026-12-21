module Vintage
  struct Repositories::ModelCheckRequest
    include Azu::Request

    # "on" when the box is ticked; a browser sends nothing for an empty one.
    getter check : String = ""

    validate check, max_bytes: 10
  end
end
