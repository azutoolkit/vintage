module Vintage
  struct Setup::InstalledRequest
    include Azu::Request

    getter installation_id : String = ""
    getter setup_action : String = ""

    validate installation_id, max_bytes: 20
    validate setup_action, max_bytes: 32
  end
end
