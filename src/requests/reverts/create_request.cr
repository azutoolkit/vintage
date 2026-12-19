module Vintage
  struct Reverts::CreateRequest
    include Azu::Request

    # The commit to take back out, as its full id.
    getter sha : String = ""

    validate sha, presence: true, match: /\A[0-9a-f]{40}\z/
  end
end
