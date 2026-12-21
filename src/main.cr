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
