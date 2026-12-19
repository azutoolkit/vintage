module Vintage
  struct Reviews::NewRequest
    include Azu::Request

    # Values to start the form with: after a refused submission, or from a link.
    getter repository : String = ""
    getter head : String = ""
    getter base : String = ""
    getter title : String = ""

    validate repository, size: 0..100
    validate head, size: 0..255
    validate base, size: 0..255
    validate title, size: 0..200
  end
end
