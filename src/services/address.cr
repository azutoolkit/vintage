module Vintage
  # The public address of this Vintage, as people and agents reach it (`APP_URL`).
  module Address
    def self.base : String
      ENV.fetch("APP_URL", "http://localhost:4000").rstrip('/')
    end

    def self.mcp : String
      "#{base}/mcp"
    end
  end
end
