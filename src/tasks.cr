require "topia"
require "./vintage"
require "./tasks/**"

# Simple hello world
Topia.task("hello")
  .command("echo 'Hello from Topia!'")

# Run with CLI
Topia.cli(ARGV)
