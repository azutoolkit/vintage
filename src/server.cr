require "./vintage"

# The web server, as `azu dev` and `azu serve` start it. A deployed Vintage runs `vintage-server web` (src/main.cr).
Vintage::Processes.web
