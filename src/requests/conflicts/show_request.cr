module Vintage
  struct Conflicts::ShowRequest
    include Azu::Request

    # Set when the page asks for itself again to refresh its live parts; such a request shows no flash message.
    getter live : String = ""

    validate live, size: 0..1
  end
end
