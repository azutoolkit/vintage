module Vintage
  # Instance-wide settings kept in the database. A secret is sealed with `Vintage::Secrets`, bound to its
  # key, so a value copied onto another row cannot be opened.
  module Settings
    def self.get(key : String) : String?
      return unless setting = Setting.find_by(key: key)
      setting.sealed ? Secrets.open(setting.value, binding(key)) : setting.value
    end

    def self.set(key : String, value : String, secret : Bool = false) : Nil
      stored = secret ? Secrets.seal(value, binding(key)) : value
      VintageDB.insert.into(:settings)
        .values(key: key, value: stored, sealed: secret, updated_at: Time.utc)
        .on_conflict(:key)
        .do_update(:value, :sealed, :updated_at)
        .commit
    end

    def self.delete(key : String) : Nil
      Setting.where(key: key).delete_all
    end

    private def self.binding(key : String) : String
      "setting:#{key}"
    end
  end
end
