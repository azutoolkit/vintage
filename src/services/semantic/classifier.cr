module Vintage
  module Semantic
    # Tags every hunk of a change. See `Semantic` for what the tags mean and `Tag.risk` for what follows.
    #
    # Order of the rules for one file: generated files and tests are decided by path, prose by extension. Every
    # other hunk is mechanical only when its changed lines show it (all comments, the same code with other
    # whitespace, a block that reappears unchanged elsewhere in the change). What is left is logic, and carries
    # `security_sensitive` or `public_api_change` in place of `internal_logic` when the path or the lines say so.
    class Classifier
      # `tags` and `risk` describe the whole file; `hunks` is the file's hunks with their tags set.
      record Result, tags : Array(String), risk : Risk, hunks : Array(Diff::Hunk)

      GENERATED = /(?:^|\/)(?:Cargo\.lock|package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|shard\.lock|Gemfile\.lock|poetry\.lock|Pipfile\.lock|uv\.lock|go\.sum|composer\.lock|mix\.lock|flake\.lock|bun\.lockb?)$|\.min\.(?:js|css)$|\.pb\.go$|_pb2(?:_grpc)?\.py$|\.g\.dart$|\.snap$|\.(?:js|css)\.map$/
      TESTS     = /(?:^|\/)(?:tests?|spec|specs|__tests__|testdata|e2e)\/|(?:_test|_spec|\.test|\.spec)\.[A-Za-z0-9]+$|(?:^|\/)test_[^\/]+\.py$|[a-z0-9]Tests?\.(?:java|kt|cs|swift)$/
      # Files that are public API whatever changes in them.
      CONTRACT = /\.proto$|\.(?:graphql|gql)$|\.d\.ts$|(?:^|\/)(?:openapi|swagger)[^\/]*\.(?:ya?ml|json)$/
      # Prose that tells agents what to do is behaviour, not documentation.
      INSTRUCTIONS = /(?:^|\/)(?:AGENTS|CLAUDE|GEMINI)\.md$|(?:^|\/)\.cursorrules$|(?:^|\/)\.(?:claude|cursor)\/|(?:^|\/)copilot-instructions\.md$/
      SECURE_PATH  = /(?:^|[\/_.\-])(?:auth|authn|authz|oauth2?|oidc|saml|sso|login|signin|sessions?|tokens?|jwt|crypto|cipher|secrets?|passwords?|passwd|credentials?|permissions?|acl|rbac|iam|polic(?:y|ies)|security|csrf|cors|sanitiz\w*|sandbox)(?:[\/_.\-]|$)|(?:^|\/)\.github\/workflows\/|(?:^|\/)Dockerfile[^\/]*$|(?:^|\/)\.env[^\/]*$|\.(?:pem|key|crt|p12)$|(?:^|\/)CODEOWNERS$|^\.vintage\//i
      SECURE_LINE  = /password|passwd|secret|api[_-]?key|private[_-]?key|access[_-]?token|\bbearer\b|\bauthorization\b|hmac|bcrypt|scrypt|argon2|pbkdf2|encrypt|decrypt|signature|\bjwt\b|csrf|\beval\s*\(|\bexec\s*\(|\bsystem\s*\(|child_process|subprocess|innerHTML|dangerouslySetInnerHTML|\|\s*safe\b|pickle\.loads|yaml\.load\s*\(|\bmd5\b|\bsha1\b|\bchmod\b|\bsudo\b|\bunsafe\b|rejectUnauthorized|InsecureSkipVerify|verify\s*=\s*False|--no-verify/i

      # A moved block has at least this many lines that are not blank.
      MOVED_MIN = 3
      # Past this many hunks nobody looks for moved blocks: the search compares every pair.
      MOVED_HUNKS = 400

      def self.classify(files : Array(Diff::FileChange)) : Array(Result)
        new(files).results
      end

      def initialize(@files : Array(Diff::FileChange))
        @moves = Moves.new(@files)
      end

      def results : Array(Result)
        @files.map_with_index { |file, index| file(file, index) }
      end

      private def file(file : Diff::FileChange, index : Int32) : Result
        whole = whole_file(file)
        hunks = file.hunks.map_with_index do |hunk, position|
          hunk.copy_with(tags: whole ? [whole] : hunk(file, hunk, index, position))
        end
        tags = whole ? [whole] : Tag.sorted(hunks.flat_map(&.tags))
        tags = [file.path.matches?(SECURE_PATH) ? Tag::SECURITY : Tag::LOGIC] if tags.empty?
        Result.new(tags, Tag.risk(tags), hunks)
      end

      # The tag that covers every hunk of the file, when its path alone decides.
      private def whole_file(file : Diff::FileChange) : String?
        path = file.path
        return Tag::GENERATED if path.matches?(GENERATED)
        return Tag::TESTS if path.matches?(TESTS)
        return Tag::COMMENTS if Language.for(path).prose && !path.matches?(INSTRUCTIONS)
        return Tag::MOVED if file.hunks.empty? && file.change == Diff::Change::RENAMED && !file.binary && !file.too_large
        nil
      end

      private def hunk(file : Diff::FileChange, hunk : Diff::Hunk, file_index : Int32, position : Int32) : Array(String)
        language = Language.for(file.path)
        lexer = Lexer.new(language)
        return [Tag::COMMENTS] if lexer.comments_only?(hunk)
        return [Tag::FORMATTING] if lexer.formatting_only?(hunk)
        return [Tag::MOVED] if @moves.moved?(file_index, position)

        changed = lexer.changed_code(hunk)
        tags = [] of String
        tags << Tag::SECURITY if file.path.matches?(SECURE_PATH) || changed.any?(&.matches?(SECURE_LINE))
        api = language.api
        tags << Tag::API if file.path.matches?(CONTRACT) || (api && changed.any?(&.matches?(api)))
        tags.empty? ? [Tag::LOGIC] : tags
      end

      # Finds blocks that one hunk removes and another adds unchanged.
      private class Moves
        def initialize(files : Array(Diff::FileChange))
          @removed = {} of {Int32, Int32} => String
          @added = {} of {Int32, Int32} => String
          return if files.sum(&.hunks.size) > MOVED_HUNKS
          files.each_with_index do |file, index|
            file.hunks.each_with_index do |hunk, position|
              @removed[{index, position}] = block(hunk, Diff::Kind::Del)
              @added[{index, position}] = block(hunk, Diff::Kind::Add)
            end
          end
        end

        # True for a hunk that only removes a block some other hunk adds, or only adds one another removes.
        def moved?(file : Int32, position : Int32) : Bool
          key = {file, position}
          removed = @removed[key]? || return false
          added = @added[key]? || return false
          return false unless removed.empty? != added.empty?
          block, others = removed.empty? ? {added, @removed} : {removed, @added}
          return false if block.count('\n') + 1 < MOVED_MIN
          needle = "\n#{block}\n"
          others.any? { |other, text| other != key && "\n#{text}\n".includes?(needle) }
        end

        private def block(hunk : Diff::Hunk, kind : Diff::Kind) : String
          hunk.lines.compact_map { |line| line.kind == kind ? line.text.strip.presence : nil }.join('\n')
        end
      end
    end
  end
end
