module Vintage
  module Api
    # The OpenAPI document of `/api/v1`. The framework describes every endpoint of the app from its request and
    # response types; this keeps the agent API's part and says how it is authenticated and how it fails.
    module Description
      PREFIX = "/api/v1/"
      SCHEME = "agentToken"
      ABOUT  = <<-TEXT
        What a coding agent does in Vintage: open a review of a pushed branch, read what reviewers said, wait for \
        instructions, answer them and ask for the change to land. Every call carries the agent's token, made under \
        Settings, Agents, as `Authorization: Bearer <token>`. The same operations are MCP tools at `/mcp`.
        TEXT
      FAILURES = {
        "401" => "No token, or one that is unknown or revoked.",
        "404" => "Nothing by that name that this agent may see.",
        "422" => "Refused. `message` says why, in words an agent can act on.",
        "429" => "Too many calls. `Retry-After` says how many seconds to wait.",
      }

      class_getter json : String { build }

      private def self.build : String
        info = Azu::OpenAPI::Info.new("Vintage agent API", Vintage::VERSION, ABOUT)
        root = Azu::OpenAPI.document(Azu::App.default, info, [Azu::OpenAPI::Server.new(Address.base)]).to_h
        paths = root["paths"]?.as?(Azu::OpenAPI::Map) || Azu::OpenAPI::Map.new
        paths.select! { |path, _| path.starts_with?(PREFIX) && !AgentGate::PUBLIC.includes?(path) }
        paths.each_value do |item|
          item.as?(Azu::OpenAPI::Map).try(&.each { |verb, operation| operation.as?(Azu::OpenAPI::Map).try { |found| describe(verb, found) } })
        end

        components = root["components"]?.as?(Azu::OpenAPI::Map) || Azu::OpenAPI::Map.new
        components.delete("responses")
        components.delete("securitySchemes")
        if schemas = components["schemas"]?.as?(Azu::OpenAPI::Map)
          used = referenced(paths, schemas)
          schemas.select! { |name, _| used.includes?(name) }
        end
        schemas = (components["schemas"] ||= Azu::OpenAPI::Map.new.as(Azu::OpenAPI::Value)).as(Azu::OpenAPI::Map)
        schemas["Error"] = map({"type" => "object", "required" => list(%w[error]), "properties" => map({
          "error" => map({"type" => "object", "required" => list(%w[code message]), "properties" => map({
            "code" => map({"type" => "string"}), "message" => map({"type" => "string"}),
          })}),
        })})
        components["securitySchemes"] = map({SCHEME => map({
          "type" => "http", "scheme" => "bearer", "description" => "An agent's token (`vtg_…`), made under Settings, Agents.",
        })})
        root["components"] = components
        root["security"] = [map({SCHEME => [] of Azu::OpenAPI::Value})] of Azu::OpenAPI::Value
        root["tags"] = [map({"name" => "Agents"})] of Azu::OpenAPI::Value
        Azu::OpenAPI::Document.new(root).to_json(pretty: true)
      end

      # One operation: a short id, one tag, and the failures as this API writes them.
      private def self.describe(verb : String, operation : Azu::OpenAPI::Map) : Nil
        operation["operationId"].as?(String).try { |id| operation["operationId"] = id.split('.').last.chomp("Endpoint").underscore }
        operation["tags"] = list(%w[Agents])
        operation.delete("security")
        responses = (operation["responses"] ||= Azu::OpenAPI::Map.new.as(Azu::OpenAPI::Value)).as(Azu::OpenAPI::Map)
        responses.reject! { |status, _| status.starts_with?('4') || status.starts_with?('5') }
        FAILURES.each do |status, text|
          next if status == "422" && verb == "get"
          next if status == "404" && !operation["parameters"]?.as?(Array).try(&.any? { |one| one.as?(Azu::OpenAPI::Map).try(&.["in"]?) == "path" })
          responses[status] = map({"description" => text, "content" => map({"application/json" => map({"schema" => map({"$ref" => "#/components/schemas/Error"})})})})
        end
        # Agents send JSON. A form body is read too, but there is no reason to describe it twice.
        operation["requestBody"]?.as?(Azu::OpenAPI::Map).try(&.["content"]?).as?(Azu::OpenAPI::Map).try(&.delete("application/x-www-form-urlencoded"))
      end

      # The schemas the paths lead to, following references from one schema to the next.
      private def self.referenced(paths : Azu::OpenAPI::Map, schemas : Azu::OpenAPI::Map) : Set(String)
        found = Set(String).new
        waiting = [] of Azu::OpenAPI::Value
        waiting << paths
        # Not `while value = waiting.pop?`: a JSON null is one of the values.
        until waiting.empty?
          value = waiting.pop
          case value
          when Array then value.each { |inner| waiting << inner }
          when Hash
            value.each do |key, inner|
              name = inner.as?(String).try(&.lchop?("#/components/schemas/")) if key == "$ref"
              if name
                waiting << schemas[name]? if found.add?(name)
              else
                waiting << inner
              end
            end
          end
        end
        found
      end

      private def self.map(pairs) : Azu::OpenAPI::Value
        result = Azu::OpenAPI::Map.new
        pairs.each { |key, value| result[key] = value.as(Azu::OpenAPI::Value) }
        result.as(Azu::OpenAPI::Value)
      end

      private def self.list(items : Array(String)) : Azu::OpenAPI::Value
        items.map(&.as(Azu::OpenAPI::Value)).as(Azu::OpenAPI::Value)
      end
    end
  end
end
