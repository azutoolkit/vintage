require "./vintage"
require "./db/migrations/*"

# The one binary a deployed Vintage runs: `vintage web`, `vintage worker`, `vintage migrate`, or `vintage all`
# where one container must be all three.
case command = ARGV.first? || "web"
when "web"     then Vintage::Processes.web
when "worker"  then Vintage::Processes.worker
when "migrate" then Vintage::Processes.migrate
when "all"     then exit Vintage::Processes.all
when "version" then puts Vintage::VERSION
when "help", "--help", "-h"
  puts Vintage::Processes.usage
else
  STDERR.puts "vintage: unknown command #{command.inspect}\n\n#{Vintage::Processes.usage}"
  exit 2
end
