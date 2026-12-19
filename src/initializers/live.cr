# Live updates go through Redis, so a change made by the worker or by another web process reaches every open
# page. Nothing connects until the first page listens or the first change is announced. The specs keep the
# in-process bus: their jobs run in place.
unless ENV["CRYSTAL_ENV"]? == "test"
  Azu::PubSub.backend = Azu::PubSub::Redis.new(Azu::PubSub::Redis.default_url)
end
