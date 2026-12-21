module Vintage
  struct Repositories::ModelKeyRequest
    include Azu::Request

    # One of `Invariants::Providers`.
    getter provider : String = ""
    # The model's name as the provider writes it. Empty takes the provider's default, where it has one.
    getter model : String = ""
    # The API key. `Invariants::Config.problem` decides; this only bounds its size.
    getter key : String = ""

    validate provider, size: 1..40
    validate model, max_bytes: 100
    validate key, size: 1..400
  end
end
