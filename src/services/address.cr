module Vintage
  # The public address of this Vintage, as people and agents reach it (`APP_URL`).
  module Address
    # `APP_URL`, else the address the host gave this service (`RENDER_EXTERNAL_URL` on Render), else localhost.
    def self.base : String
      (ENV["APP_URL"]?.presence || ENV["RENDER_EXTERNAL_URL"]?.presence || "http://localhost:4000").rstrip('/')
    end

    def self.mcp : String
      "#{base}/mcp"
    end
  end
end
