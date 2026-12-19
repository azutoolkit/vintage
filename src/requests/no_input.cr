module Vintage
  # The contract of an endpoint that reads nothing from the request but its path.
  struct NoInput
    include Azu::Request
  end
end
