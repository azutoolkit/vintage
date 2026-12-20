module Vintage
  module Policy
    # Where a repository keeps rules of its own.
    REPOSITORY_FILE = ".vintage/policy.yml"
    # The name a need or a waiver carries when the policy's `reverts` setting decided it.
    REVERTS = "reverts"

    # Path patterns in a policy rule. `*` and `?` stay inside one path segment, `**` crosses segments, and a
    # pattern without a slash matches a file name in any directory (`*.sql` matches `db/a.sql`).
    module Glob
      MAX = 200

      def self.valid?(pattern : String) : Bool
        !pattern.empty? && pattern.bytesize <= MAX && !pattern.matches?(/[\x00-\x1f\\]/) && pattern != "/"
      end

      def self.regex(pattern : String) : Regex
        pattern = pattern.lchop('/')
        source = String.build do |io|
          io << "(?:.*/)?" unless pattern.includes?('/')
          index = 0
          while index < pattern.size
            char = pattern[index]
            if char == '*' && pattern[index + 1]? == '*'
              if pattern[index + 2]? == '/'
                io << "(?:[^/]+/)*"
                index += 3
              else
                io << ".*"
                index += 2
              end
            elsif char == '*'
              io << "[^/]*"
              index += 1
            elsif char == '?'
              io << "[^/]"
              index += 1
            else
              io << Regex.escape(char.to_s)
              index += 1
            end
          end
        end
        Regex.new("\\A#{source}\\z")
      end
    end
  end
end
