require "spec"
require "log/spec"

ENV["CRYSTAL_ENV"] = "test"
# The specs sign in many times from one address; the per-address limit is covered by its own spec.
ENV["AUTH_THROTTLE_ADDRESS"] ||= "100000"
ENV["AUTH_THROTTLE_LOGIN"] ||= "100000"

# Git mirrors and the repositories they are fetched from live in a scratch directory, emptied before every example.
SCRATCH = File.join(Dir.tempdir, "vintage-spec-#{Process.pid}")
ENV["VINTAGE_MIRRORS"] = File.join(SCRATCH, "mirrors")

require "../src/vintage"
require "./support/*"

# Every example starts from an empty database, no GitHub App, a fake GitHub, repositories on disk (none yet)
# and jobs that run in place.
Spec.before_each do
  Database.clean
  Azu.cache.clear
  FileUtils.rm_rf(SCRATCH)
  Vintage::Hosts.current = Vintage::Hosts::Local.new(File.join(SCRATCH, "origin"))
  Vintage::GitHub::Credentials.reset
  Vintage::GitHub.api = FakeGitHub.new
  Vintage::Background.inline = true
  Vintage::Agents::RateLimit.reset
end

Spec.after_suite { FileUtils.rm_rf(SCRATCH) }
