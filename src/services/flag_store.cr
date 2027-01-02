require "azu/features"

module Vintage
  # The switches of the feature flags, as settings in PostgreSQL. What holds landing has to outlive a restart of Redis, which may keep
  # nothing, and be the same for the web process and the worker at once: so nothing is remembered here, and a database that does not
  # answer is an error, never "on".
  class FlagStore < Azu::Features::Store
    def get(name : String) : Azu::Features::State?
      Settings.get(key(name)).try { |text| Azu::Features::State.from_json(text) }
    end

    def put(name : String, state : Azu::Features::State) : Nil
      Settings.set(key(name), state.to_json)
    end

    def delete(name : String) : Nil
      Settings.delete(key(name))
    end

    private def key(name : String) : String
      "flag:#{name}"
    end
  end
end

Azu::CONFIG.features.store = Vintage::FlagStore.new
