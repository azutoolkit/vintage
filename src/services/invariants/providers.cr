module Vintage
  module Invariants
    # Who can be asked. The list is fixed: an owner picks a name, never types an address, so the model check
    # cannot be made to call some other host.
    record Provider, id : String, name : String, host : String, path : String, messages : Bool, default_model : String do
      # Claude's own Messages API; the others speak the Chat Completions shape.
      def messages? : Bool
        messages
      end
    end

    module Providers
      ANTHROPIC = Provider.new("anthropic", "Claude (Anthropic)", "api.anthropic.com", "/v1/messages", true, "claude-opus-5-5")
      OPENAI    = Provider.new("openai", "OpenAI", "api.openai.com", "/v1/chat/completions", false, "")
      GEMINI    = Provider.new("gemini", "Gemini (Google)", "generativelanguage.googleapis.com", "/v1beta/openai/chat/completions", false, "")
      GROK      = Provider.new("grok", "Grok (xAI)", "api.x.ai", "/v1/chat/completions", false, "")

      ALL = [ANTHROPIC, OPENAI, GEMINI, GROK]

      def self.find(id : String) : Provider?
        ALL.find { |provider| provider.id == id }
      end
    end
  end
end
