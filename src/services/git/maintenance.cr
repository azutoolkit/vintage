module Vintage
  module Git
    # Keeps the mirrors small, one at a time: every fetch leaves a pack behind, and Git is not allowed to clean up by
    # itself (`Command::BOUNDS`). The worker runs it now and then; it is safe to repeat and to run twice at once.
    module Maintenance
      # Soon after the start, since what the last process left may be what ended it, then every hour.
      FIRST = 1.minute
      EVERY = 1.hour

      # Looks at every mirror on the volume, also one whose repository is gone. Returns how many it repacked. A mirror
      # that could not be repacked is logged and left for the next round; the others still get their turn.
      def self.run(root : String = Mirror.root) : Int32
        return 0 unless Dir.exists?(root)
        Dir.children(root).sort!.count do |name|
          next false unless name.ends_with?(".git")
          repack(Mirror.new(File.join(root, name)), name)
        end
      end

      private def self.repack(mirror : Mirror, name : String) : Bool
        started = Time.instant
        return false unless mirror.maintain
        Log.info { "mirror #{name}: repacked in #{(Time.instant - started).total_seconds.round(1)} seconds" }
        true
      rescue ex : Error
        Log.warn { "mirror #{name} was not repacked: #{ex.logged}" }
        false
      rescue ex : IO::Error
        Log.warn { "mirror #{name} was not repacked: #{ex.message}" }
        false
      end
    end
  end
end
