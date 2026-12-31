module Vintage
  # The connections PostgreSQL advisory locks are held on. Such a lock belongs to its connection, so whoever holds one
  # keeps a pooled connection for as long as the work lasts, and the work asks the same pool for others. Were every
  # connection held that way, each holder would wait for one that no other gives back.
  #
  # So at most half of the pool holds locks at a time, whatever the queues are set to. The others wait for a place
  # before they take a connection, in the order they came.
  class AdvisoryLocks
    # For a pool that names no maximum.
    DEFAULT = 5

    @@current : AdvisoryLocks?

    # Yields a connection to take an advisory lock on. Give the lock back before the block ends.
    def self.connection(&)
      current.hold do
        VintageDB.exec_query { |connection| yield connection }
      end
    end

    # The places of this process, as many as its pool allows.
    def self.current : AdvisoryLocks
      @@current ||= new(limit(VintageDB.pool_stats.max))
    end

    # Forgets who holds a place. For the simulation, whose universes end in the middle of things.
    def self.reset : Nil
      @@current = nil
    end

    # How many of a pool's connections may hold locks. A pool of one has none to spare: a holder then waits in vain.
    def self.limit(pool : Int32) : Int32
      pool > 0 ? {pool // 2, 1}.max : DEFAULT
    end

    def initialize(limit : Int32)
      @places = ::Channel(Nil).new(limit)
      @holders = Set(Fiber).new
      @mutex = Mutex.new
    end

    # Runs the block with a place, after waiting for one. A fiber that has one already goes on with it: where
    # background work runs in place (`Background.inline?`), a landing writes pull requests while it holds its own lock.
    def hold(&)
      fiber = Fiber.current
      nested = @mutex.synchronize { @holders.includes?(fiber) }
      take(fiber) unless nested
      begin
        yield
      ensure
        give_back(fiber) unless nested
      end
    end

    private def take(fiber : Fiber) : Nil
      @places.send(nil)
      @mutex.synchronize { @holders << fiber }
    end

    private def give_back(fiber : Fiber) : Nil
      @mutex.synchronize { @holders.delete(fiber) }
      @places.receive
    end
  end
end
