module Vintage
  struct Setup::CreateRequest
    include Azu::Request

    # The GitHub organization that will own the app; empty for the signed-in GitHub user's own account.
    getter owner : String = ""
    # The operator's setup code, asked for in production.
    getter code : String = ""

    validate owner, size: 0..39
    validate code, max_bytes: 256
  end
end
