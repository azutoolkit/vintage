module Vintage
  module PullRequests
    # The text of a mirrored pull request. Vintage owns one block of it, between two HTML comments; whatever
    # the author wrote around that block on GitHub is left alone.
    module Body
      START = "<!-- vintage:start -->"
      STOP  = "<!-- vintage:end -->"
      BLOCK = /\n*#{Regex.escape(START)}.*?#{Regex.escape(STOP)}\n*/m

      def self.block(lines : Array(String)) : String
        "#{START}\n---\n#{lines.join("\n\n")}\n#{STOP}"
      end

      # `existing` with Vintage's block replaced, or added at the end.
      def self.merge(existing : String, block : String) : String
        rest = without_block(existing)
        rest.empty? ? block : "#{rest}\n\n#{block}"
      end

      def self.without_block(body : String) : String
        body.gsub(BLOCK, "\n\n").strip
      end

      # What the author said the change is for, as the pull request's own text.
      def self.prose(review : Review, claims : Array(Claim)) : String
        String.build do |text|
          text << review.intent.strip
          text << "\n\n**Why:** " << review.why.strip unless review.why.strip.empty?
          unless claims.empty?
            text << "\n\n**Claims**\n"
            claims.each do |claim|
              text << "\n- " << claim.body.strip.gsub(/\s*\n\s*/, " ")
              claim.path.try { |path| text << " (`" << path << (claim.line ? ":#{claim.line}" : "") << "`)" }
            end
          end
        end.strip
      end

      # A handle in a sentence Vintage wrote must not notify whoever has that name on GitHub.
      def self.quiet(sentence : String) : String
        sentence.gsub(/(?<![`\w])@([A-Za-z0-9][A-Za-z0-9\/-]*)/) { "`@#{$1}`" }
      end
    end
  end
end
