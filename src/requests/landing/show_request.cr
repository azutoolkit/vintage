module Vintage
  struct Landing::ShowRequest
    include Azu::Request

    # Set when the page asks for itself again to refresh its live parts; such a request shows no flash message.
    getter live : String = ""

    validate live, max_bytes: 8
  end
end
