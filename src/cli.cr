require "./cli/runner"

# The `vintage` command: a client of a Vintage server's /api/v1. Standard library only.
exit Vintage::Cli.run(ARGV, ENV.to_h, STDOUT, STDERR)
