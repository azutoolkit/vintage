require "openssl/cipher"
require "openssl/hmac"
require "base64"

module Vintage
  # Seals the secrets Vintage keeps in its database (the GitHub App's private key, client secret and webhook
  # secret) with AES-256-GCM under `VINTAGE_SECRETS_KEY`.
  #
  # Every value is sealed for a *binding*, the name of the place it is stored in. The binding picks the key, so a
  # sealed value copied into another row or column does not open there. Changing `VINTAGE_SECRETS_KEY` makes every
  # stored secret unreadable: keep it as carefully as the database itself.
  module Secrets
    class Error < Exception
    end

    VERSION  = "v1"
    IV_BYTES = 12

    def self.seal(plain : String, binding : String) : String
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = key_for(binding)
      iv = Random::Secure.random_bytes(IV_BYTES)
      cipher.iv = iv
      sealed = IO::Memory.new
      sealed.write cipher.update(plain)
      sealed.write cipher.final
      {VERSION, encode(iv), encode(sealed.to_slice), encode(cipher.gcm_tag)}.join('.')
    end

    # Raises `Error` when the value was sealed with another key, for another binding, or was altered.
    def self.open(sealed : String, binding : String) : String
      version, iv, body, tag = parts(sealed)
      raise Error.new("unknown format #{version.inspect}") unless version == VERSION
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.decrypt
      cipher.key = key_for(binding)
      cipher.iv = decode(iv)
      cipher.gcm_tag = decode(tag)
      plain = IO::Memory.new
      plain.write cipher.update(decode(body))
      plain.write cipher.final
      plain.to_s
    rescue ex : OpenSSL::Error | Base64::Error
      raise Error.new("the stored secret for #{binding} cannot be opened: was VINTAGE_SECRETS_KEY changed?")
    end

    private def self.parts(sealed : String) : {String, String, String, String}
      pieces = sealed.split('.')
      raise Error.new("not a sealed value") unless pieces.size == 4
      {pieces[0], pieces[1], pieces[2], pieces[3]}
    end

    private def self.key_for(binding : String) : Bytes
      OpenSSL::HMAC.digest(:sha256, master, binding)
    end

    @@master : String?

    private def self.master : String
      @@master ||= Azu::Env.secret("VINTAGE_SECRETS_KEY")
    end

    private def self.encode(bytes : Bytes) : String
      Base64.urlsafe_encode(bytes, padding: false)
    end

    private def self.decode(text : String) : Bytes
      Base64.decode(text)
    end
  end
end
