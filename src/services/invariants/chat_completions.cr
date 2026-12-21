module Vintage
  module Invariants
    # The Chat Completions shape OpenAI, Gemini and Grok accept: the request and how its answer is read. Pure.
    module ChatCompletions
      def self.headers(chosen : Config::Chosen) : HTTP::Headers
        HTTP::Headers{"content-type" => "application/json", "authorization" => "Bearer #{chosen.key}", "user-agent" => "vintage"}
      end

      def self.body(chosen : Config::Chosen, prompt : Prompt) : String
        {
          "model"           => chosen.model,
          "messages"        => [{"role" => "system", "content" => prompt.system}, {"role" => "user", "content" => prompt.user}],
          "response_format" => {
            "type"        => "json_schema",
            "json_schema" => {"name" => "invariant_check", "strict" => true, "schema" => Prompt::SCHEMA},
          },
        }.to_json
      end

      def self.read(status : Int32, body : String, provider : String = "The provider") : Answer
        raise Invariants.refusal(provider, status, Invariants.detail(body)) unless status == 200
        doc = JSON.parse(body)
        choice = doc["choices"].as_a.first
        message = choice["message"]
        case choice["finish_reason"]?.try(&.as_s?)
        when "content_filter" then raise Declined.new("#{provider} declined to read this change.")
        when "length"         then raise Unusable.new("#{provider}'s answer was cut off before it finished.")
        end
        raise Declined.new("#{provider} declined to read this change.") if message["refusal"]?.try(&.as_s?).try(&.presence)
        text = message["content"]?.try(&.as_s?) || ""
        raise Unusable.new("#{provider} answered without any text.") if text.strip.empty?
        usage = doc["usage"]?
        Answer.new(text, doc["model"]?.try(&.as_s?) || "", count(usage, "prompt_tokens"), count(usage, "completion_tokens"))
      rescue JSON::ParseException | TypeCastError | KeyError | IndexError | Enumerable::EmptyError
        raise Unusable.new("#{provider}'s answer could not be read.")
      end

      private def self.count(usage : JSON::Any?, name : String) : Int32
        usage.try(&.[name]?).try(&.as_i?) || 0
      end
    end
  end
end
