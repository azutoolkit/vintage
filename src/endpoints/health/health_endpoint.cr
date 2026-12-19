module Vintage::Health
  struct HealthEndpoint
    include Azu::Endpoint(HealthRequest, HealthPage)

    get "/health"

    def call : HealthPage
      HealthPage.new(
        status: "ok",
        version: Vintage::VERSION,
        timestamp: Time.utc
      )
    end
  end
end
