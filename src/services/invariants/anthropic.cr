module Vintage
  module Invariants
    # Claude's Messages API: the request and how its answer is read. Pure, so the specs check both without a
    # connection.
    module Anthropic
      VERSION    = "2026-10-21"
      FALLBACK   = "server-side-fallback-2026-07-01"
      MAX_TOKENS = 16_000
      EFFORT     = "medium"

      # Models that can hand a declined request to a fallback model inside the same call.
      FALLBACKS = %w[claude-fable-5-2 claude-fable-5-1 claude-opus-5-5 claude-opus-5 claude-sonnet-5-5]
      # Older models that turn the effort setting down.
      NO_EFFORT = /(haiku|sonnet)-4-5/

      def self.headers(chosen : Config::Chosen) : HTTP::Headers
        headers = HTTP::Headers{"content-type" => "application/json", "x-api-key" => chosen.key,
                                "anthropic-version" => VERSION, "user-agent" => "vintage"}
        headers["anthropic-beta"] = FALLBACK if fallbacks?(chosen.model)
        headers
      end

      def self.body(chosen : Config::Chosen, prompt : Prompt) : String
        JSON.build do |json|
          json.object do
            json.field "model", chosen.model
            json.field "max_tokens", MAX_TOKENS
            json.field "system", prompt.system
            json.field "messages", [{"role" => "user", "content" => prompt.user}]
            json.field "output_config" do
              json.object do
                json.field "effort", EFFORT unless chosen.model.matches?(NO_EFFORT)
                json.field "format", {"type" => "json_schema", "schema" => Prompt::SCHEMA}
              end
            end
            json.field "fallbacks", "default" if fallbacks?(chosen.model)
          end
        end
      end

      def self.fallbacks?(model : String) : Bool
        FALLBACKS.includes?(model)
      end

      # Why the model stopped is looked at before what it wrote: a declined or cut-off answer is not an answer.
      def self.read(status : Int32, body : String) : Answer
        raise Invariants.refusal("Claude", status, Invariants.detail(body)) unless status == 200
        doc = JSON.parse(body)
        case doc["stop_reason"]?.try(&.as_s?)
        when "refusal"    then raise Declined.new("Claude declined to read this change.")
        when "max_tokens" then raise Unusable.new("Claude's answer was cut off before it finished.")
        end
        text = doc["content"].as_a.compact_map { |block| block["text"]?.try(&.as_s?) if block["type"]?.try(&.as_s?) == "text" }.join
        raise Unusable.new("Claude answered without any text.") if text.strip.empty?
        usage = doc["usage"]?
        Answer.new(text, doc["model"]?.try(&.as_s?) || "", count(usage, "input_tokens"), count(usage, "output_tokens"))
      rescue JSON::ParseException | TypeCastError | KeyError
        raise Unusable.new("Claude's answer could not be read.")
      end

      private def self.count(usage : JSON::Any?, name : String) : Int32
        usage.try(&.[name]?).try(&.as_i?) || 0
      end
    end
  end
end
