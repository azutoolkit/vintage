module Vintage
  module Invariants
    # An organization's choice of model and its API key. The key is kept sealed (`Vintage::Settings`), and is
    # never shown again, logged or put in an error. Without a key nothing is ever sent.
    module Config
      record Chosen, provider : Provider, model : String, key : String

      MODEL = /\A[A-Za-z0-9][A-Za-z0-9._:\/-]{0,99}\z/
      KEY   = /\A[\x21-\x7E]{16,400}\z/

      # What is wrong with what an owner typed, or nil.
      def self.problem(provider : Provider?, model : String, key : String) : String?
        return "Choose one of the listed providers." unless provider
        return "Name the model, as #{provider.name} writes it." if model.empty? && provider.default_model.empty?
        return "A model name is letters, digits, dots, dashes, colons and slashes." unless model.empty? || model.matches?(MODEL)
        "That does not look like an API key: 16 to 400 characters without spaces." unless key.matches?(KEY)
      end

      def self.set(organization : Organization, provider : Provider, model : String, key : String) : Nil
        id = organization.id.not_nil!
        Settings.set(name(id, "provider"), provider.id)
        Settings.set(name(id, "name"), model.presence || provider.default_model)
        Settings.set(name(id, "key"), key, secret: true)
        Settings.delete(name(id, "error"))
      end

      def self.set?(organization : Organization) : Bool
        Setting.where(key: name(organization.id.not_nil!, "key")).exists?
      end

      # The provider and the model, without opening the key: for a page.
      def self.shown(organization : Organization) : {Provider, String}?
        id = organization.id.not_nil!
        return unless set?(organization)
        provider = Settings.get(name(id, "provider")).try { |stored| Providers.find(stored) } || return
        {provider, Settings.get(name(id, "name")) || provider.default_model}
      end

      # Raises `Secrets::Error` when the key can no longer be opened.
      def self.for(organization : Organization) : Chosen?
        provider, model = shown(organization) || return
        key = Settings.get(name(organization.id.not_nil!, "key")) || return
        Chosen.new(provider, model, key)
      end

      # Forgets the key and switches the check off everywhere: a key set later does not start sending again
      # by itself.
      def self.remove(organization : Organization) : Nil
        id = organization.id.not_nil!
        %w[provider name key error].each { |part| Settings.delete(name(id, part)) }
        Repository.where(organization_id: id, model_check: true).update_all(model_check: false, updated_at: Time.utc)
      end

      # Why the provider last turned the key down, until an answer arrives.
      def self.last_error(organization : Organization) : String?
        Settings.get(name(organization.id.not_nil!, "error"))
      end

      def self.failed(organization : Organization, reason : String) : Nil
        Settings.set(name(organization.id.not_nil!, "error"), "#{reason} (#{Time.utc.to_s("%Y-%m-%d %H:%M")} UTC)")
      end

      def self.worked(organization : Organization) : Nil
        Settings.delete(name(organization.id.not_nil!, "error"))
      end

      private def self.name(organization_id : Int64, part : String) : String
        "model.#{part}.#{organization_id}"
      end
    end
  end
end
