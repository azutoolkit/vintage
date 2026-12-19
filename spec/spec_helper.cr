require "spec"

ENV["CRYSTAL_ENV"] = "test"
# The specs sign in many times from one address; the per-address limit is covered by its own spec.
ENV["AUTH_THROTTLE_ADDRESS"] ||= "100000"
ENV["AUTH_THROTTLE_LOGIN"] ||= "100000"

require "../src/vintage"
require "./support/*"

# Every example starts from an empty database, no GitHub App, a fake GitHub, and jobs that run in place.
Spec.before_each do
  Database.clean
  Vintage::GitHub::Credentials.reset
  Vintage::GitHub.api = FakeGitHub.new
  Vintage::Background.inline = true
end
