module Vintage
  struct Reviews::CreateRequest
    include Azu::Request

    getter repository : String = ""
    # A branch name or a full commit id.
    getter head : String = ""
    # The branch the change is for; the repository's default branch when blank.
    getter base : String = ""
    getter title : String = ""
    getter intent : String = ""
    getter why : String = ""
    # One claim per line, each optionally ending in `path:line`.
    getter claims : String = ""

    validate repository, size: 1..100
    validate head, size: 1..255
    validate base, size: 0..255
    validate title, size: 0..400
    validate intent, max_bytes: 32_000
    validate why, max_bytes: 32_000
    validate claims, max_bytes: 8_000
  end
end
