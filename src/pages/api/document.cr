module Vintage
  # The API's description, already written as JSON.
  struct Api::Document
    include Azu::Response

    def initialize(@json : String)
    end

    def render
      @json
    end
  end
end
