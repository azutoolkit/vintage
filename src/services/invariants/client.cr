require "http/client"

module Vintage
  module Invariants
    # What a provider said: the text of its answer, the model that wrote it and what it counted.
    record Answer, text : String, model : String, input_tokens : Int32 = 0, output_tokens : Int32 = 0

    # The provider declined to read the change.
    class Declined < Exception
    end

    # The provider did not accept the key.
    class Rejected < Exception
    end

    # The provider is busy or cannot be reached: worth asking again.
    class Unavailable < Exception
    end

    # The provider answered something that cannot be used. The message is a sentence for a person and never
    # contains the key.
    class Unusable < Exception
    end

    # The one place a model is asked. The specs put a recorder here; nothing else opens a connection.
    abstract class Client
      abstract def ask(chosen : Config::Chosen, prompt : Prompt) : Answer
    end

    # The real one: HTTPS to the provider's own host, certificates checked, with timeouts.
    class Http < Client
      CONNECT = 10.seconds
      READ    = 5.minutes

      def ask(chosen : Config::Chosen, prompt : Prompt) : Answer
        provider = chosen.provider
        client = HTTP::Client.new(provider.host, tls: true)
        client.connect_timeout = CONNECT
        client.read_timeout = READ
        if provider.messages?
          response = client.post(provider.path, Anthropic.headers(chosen), Anthropic.body(chosen, prompt))
          Anthropic.read(response.status_code, response.body)
        else
          response = client.post(provider.path, ChatCompletions.headers(chosen), ChatCompletions.body(chosen, prompt))
          ChatCompletions.read(response.status_code, response.body, provider.name)
        end
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error
        raise Unavailable.new("#{chosen.provider.name} could not be reached.")
      ensure
        client.try(&.close)
      end
    end

    # What a failed request means, the same for every provider.
    def self.refusal(provider : String, status : Int32, detail : String) : Exception
      case status
      when 401, 403      then Rejected.new("#{provider} did not accept the key.")
      when 408, 429, 529 then Unavailable.new("#{provider} is busy or over its limit.")
      when 500..599      then Unavailable.new("#{provider} had an error of its own (#{status}).")
      else                    Unusable.new("#{provider} did not accept the request (#{status})#{detail.empty? ? "" : ": #{detail}"}.")
      end
    end

    # A provider's own error sentence, bounded and without control characters.
    def self.detail(body : String) : String
      message = JSON.parse(body).dig?("error", "message").try(&.as_s?) || ""
      message.gsub(/[\x00-\x1F\x7F]/, ' ').strip.rchop('.')[0, 200]
    rescue JSON::ParseException | TypeCastError
      ""
    end
  end
end
