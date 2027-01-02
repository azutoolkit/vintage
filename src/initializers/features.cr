# The feature flags. Where their switches are kept is `Vintage::FlagStore`'s to say: `azu db:migrate` loads this file without the services.
require "azu/features"

Azu::Features.define :landing, default: true, description: "Changes land. Off: every landing queue stands still and no branch moves"
