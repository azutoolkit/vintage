module Vintage
  # For the endpoints behind `AgentGate`: the agent that is calling, and its operations.
  module AgentAccess
    private def agent! : Agent
      context.principal.as?(Agents::Principal).try(&.agent) || raise Api::Error.new(401, "unauthorized", "Send the agent's token as `Authorization: Bearer <token>`.")
    end

    private def operations : Agents::Operations
      Agents::Operations.new(agent!)
    end

    # Runs an operation and turns what it refuses into the API's errors.
    private def answering(&)
      yield
    rescue ex : Agents::Refused
      raise Api::Error.new(422, "refused", ex.message || "Refused")
    rescue ex : Agents::Missing
      raise Api::Error.new(404, "not_found", ex.message || "Not found")
    end

    private def id_param(name : String) : Int64
      params[name].to_s.to_i64? || raise Api::Error.new(404, "not_found", "Not found")
    end

    private def number_param : Int32
      number = params["number"].to_s.lchop("V-").to_i?
      raise Api::Error.new(404, "not_found", "Not found") unless number && number > 0
      number
    end
  end
end
