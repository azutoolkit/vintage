# First of all, a Vintage given `JOOBQUI_URL` and `JOOBQUI_JOIN_TOKEN` takes its Redis connection from that JoobQUI
# server (`Vintage::Join`). JoobQ reads its configuration as soon as it is required, so this runs before
# `./vintage`; `.env` is loaded first, as `./vintage` does itself. `all` asks once for the processes it starts.
require "azu/env"
Azu::Env.load_all
require "./join"
Vintage::Join.boot if ARGV.first?.in?("worker", "all")

require "./vintage"
require "./db/migrations/*"

# The binary a deployed Vintage runs: `vintage-server web`, `vintage-server worker`, `vintage-server migrate`, or
# `vintage-server all` where one container must be all three. `vintage` itself is the command-line client
# (`src/cli.cr`).
case command = ARGV.first? || "web"
when "web"     then Vintage::Processes.web
when "worker"  then Vintage::Processes.worker
when "migrate" then Vintage::Processes.migrate
when "all"     then exit Vintage::Processes.all
when "version" then puts Vintage::VERSION
when "help", "--help", "-h"
  puts Vintage::Processes.usage
else
  STDERR.puts "vintage-server: unknown command #{command.inspect}\n\n#{Vintage::Processes.usage}"
  exit 2
end
