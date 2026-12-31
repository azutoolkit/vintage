require "../spec_helper"

private def early(locks : Vintage::AdvisoryLocks) : Int32
  locks.hold { return 1 }
  2
end

# Whether a place is free, without waiting for ever when none is.
private def free?(locks : Vintage::AdvisoryLocks) : Bool
  taken = Channel(Nil).new(1)
  spawn { locks.hold { taken.send(nil) } }
  select
  when taken.receive
    true
  when timeout(1.second)
    false
  end
end

describe Vintage::AdvisoryLocks do
  it "lets half of the pool hold locks, and always one" do
    {1 => 1, 2 => 1, 3 => 1, 4 => 2, 10 => 5, 0 => 5}.each do |pool, limit|
      Vintage::AdvisoryLocks.limit(pool).should eq limit
    end
  end

  it "has no more holders than places, and lets the others in as places come free" do
    locks = Vintage::AdvisoryLocks.new(3)
    inside = most = 0
    done = Channel(Nil).new(12)
    12.times do
      spawn do
        locks.hold do
          inside += 1
          most = {most, inside}.max
          sleep 5.milliseconds
          inside -= 1
        end
        done.send(nil)
      end
    end
    12.times { done.receive }
    most.should eq 3
  end

  it "does not have a holder wait for itself" do
    locks = Vintage::AdvisoryLocks.new(1)
    done = Channel(Nil).new(1)
    spawn { locks.hold { locks.hold { done.send(nil) } } }
    select
    when done.receive
    when timeout(1.second)
      fail "the second hold waited for the first"
    end
    free?(locks).should be_true
  end

  it "keeps the place of a holder when a hold inside it ends" do
    locks = Vintage::AdvisoryLocks.new(1)
    locks.hold do
      locks.hold { }
      free?(locks).should be_false
    end
  end

  it "has the place back after an error and after a return" do
    locks = Vintage::AdvisoryLocks.new(1)
    expect_raises(Exception, "broken") { locks.hold { raise "broken" } }
    free?(locks).should be_true
    early(locks).should eq 1
    free?(locks).should be_true
  end
end
