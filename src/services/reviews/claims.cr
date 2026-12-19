module Vintage
  module Reviews
    # What the author says a change does. A claim can point at a line of the new code; the review page shows
    # whether that line is part of the diff on screen, which is all Vintage checks about a claim.
    module Claims
      MAX      =  12
      BODY_MAX = 300
      # "… src/auth/verify.rs:38" at the end of a line.
      POINTER = /\s+@?\s*([^\s:@]+\.[A-Za-z0-9_]+|[^\s:@]*\/[^\s:@]+):(\d{1,7})\s*\z/

      record Input, body : String, path : String? = nil, line : Int32? = nil

      # One claim per line; a line may end with `path:line`.
      def self.parse(text : String) : Array(Input)
        text.each_line.compact_map do |raw|
          line = raw.strip.lchop("- ").lchop("* ").strip
          next if line.empty?
          if match = line.match(POINTER)
            body = line[0, match.begin(0)].rstrip(" @(").strip
            Input.new((body.presence || line)[0, BODY_MAX], match[1], match[2].to_i)
          else
            Input.new(line[0, BODY_MAX])
          end
        end.first(MAX).to_a
      end

      def self.store(review : Review, claims : Array(Input)) : Nil
        claims.first(MAX).each_with_index do |claim, position|
          Claim.new(review.id.not_nil!, position, claim.body[0, BODY_MAX], claim.path, claim.line).save!
        end
      end

      # `anchor` is where the claim's line is in the diff of `files`, nil when it is not part of it.
      record Checked, claim : Claim, anchor : String?

      def self.check(claims : Array(Claim), files : Array(Workspace::Shown)) : Array(Checked)
        claims.map { |claim| Checked.new(claim, anchor(claim, files)) }
      end

      private def self.anchor(claim : Claim, files : Array(Workspace::Shown)) : String?
        path = claim.path || return nil
        matches = files.select { |shown| shown.change.path == path }
        matches = files.select { |shown| shown.change.path.ends_with?("/#{path}") } if matches.empty?
        file = matches.first? || return nil
        return nil unless matches.size == 1
        line = claim.line || return file.anchor
        inside = file.change.hunks.any? { |hunk| hunk.new_count > 0 && line >= hunk.new_start && line < hunk.new_start + hunk.new_count }
        inside ? "#{file.anchor}-R#{line}" : nil
      end
    end
  end
end
