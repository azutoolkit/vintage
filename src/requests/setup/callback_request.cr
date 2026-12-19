module Vintage
  struct Setup::CallbackRequest
    include Azu::Request

    # GitHub's one-time code for the app it just created, and the state this server issued.
    getter code : String = ""
    getter state : String = ""

    validate code, max_bytes: 256
    validate state, max_bytes: 512
  end
end
