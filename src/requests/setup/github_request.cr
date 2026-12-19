module Vintage
  struct Setup::GithubRequest
    include Azu::Request

    getter owner : String = ""

    validate owner, size: 0..39
  end
end
