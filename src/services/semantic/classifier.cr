module Vintage
  module Semantic
    # Tags every hunk of a change. See `Semantic` for what the tags mean and `Tag.risk` for what follows.
    #
    # Order of the rules for one file: generated files and tests are decided by path, prose by extension. Every
    # other hunk is mechanical only when its changed lines show it (all comments, the same code with other
    # whitespace, a block that reappears unchanged elsewhere in the change). What is left is logic, and carries
    # `security_sensitive` or `public_api_change` in place of `internal_logic` when the path or the lines say so.
    #
    # Two tags are about what the code promises rather than what it does. `contract_change` marks Azu's
    # `azu.contracts.lock` and the lines that declare a promise (`validate`, `expects`, `ensures`, `invariant`).
    # `test_weakened` replaces `test_only` on a hunk of a test that checks less than before: it skips or focuses
    # an example, or removes examples or assertions the rest of the file does not add back.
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
      # Azu's lockfile of contracts, `validate` rules and the OpenAPI document (`azu contracts:accept` writes it).
      CONTRACTS_LOCK = /(?:^|\/)azu\.contracts\.lock$/
      # A line that declares a promise: a request's `validate` rule or an `Azu::Contract` clause.
      PROMISE = /^\s*(?:validate|expects|ensures|invariant)\b/
      # An example or a group of examples, in the common test frameworks.
      EXAMPLE = /^\s*(?:it|specify|describe|context|test|scenario|feature)\b[\s(]|^\s*(?:async\s+)?def\s+test_|^\s*func\s+Test[A-Z_]|^\s*@Test\b|^\s*\[(?:Test|Fact|Theory)\]|#\[test\]/
      # An assertion.
      ASSERTION = /\.should(?:_not)?\b|\bexpect\s*[({]|\bassert(?:_\w+|[A-Z]\w*)?\s*[!(]|\bassert\s|\bt\.(?:Error|Fatal)f?\(|\brequire\.\w+\(/
      # A line that turns an example off or makes the run skip the others.
      SKIPS       = /\b(?:pending|skip|xit|xdescribe|xcontext|xtest|fit|fdescribe|fcontext)\b[\s(]|focus:\s*true|\.(?:only|skip)\s*\(|@(?:pytest\.mark\.skip|unittest\.skip|Disabled|Ignore)\b|\bt\.Skip(?:Now|f)?\(|#\[ignore\]/
      SECURE_LINE = /password|passwd|secret|api[_-]?key|private[_-]?key|access[_-]?token|\bbearer\b|\bauthorization\b|hmac|bcrypt|scrypt|argon2|pbkdf2|encrypt|decrypt|signature|\bjwt\b|csrf|\beval\s*\(|\bexec\s*\(|\bsystem\s*\(|child_process|subprocess|innerHTML|dangerouslySetInnerHTML|\|\s*safe\b|pickle\.loads|yaml\.load\s*\(|\bmd5\b|\bsha1\b|\bchmod\b|\bsudo\b|\bunsafe\b|rejectUnauthorized|InsecureSkipVerify|verify\s*=\s*False|--no-verify/i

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
        weakened = whole == Tag::TESTS ? Weakening.new(file) : nil
        hunks = file.hunks.map_with_index do |hunk, position|
          tags = if weakened
                   weakened.weakens?(hunk) ? [Tag::WEAKENED] : [Tag::TESTS]
                 elsif whole
                   [whole]
                 else
                   hunk(file, hunk, index, position)
                 end
          hunk.copy_with(tags: tags)
        end
        tags = whole && !weakened ? [whole] : Tag.sorted(hunks.flat_map(&.tags))
        tags = [Tag::TESTS] if weakened && tags.empty?
        tags = [file.path.matches?(SECURE_PATH) ? Tag::SECURITY : Tag::LOGIC] if tags.empty?
        Result.new(tags, Tag.risk(tags), hunks)
      end

      # The tag that covers every hunk of the file, when its path alone decides.
      private def whole_file(file : Diff::FileChange) : String?
        path = file.path
        return Tag::CONTRACT if path.matches?(CONTRACTS_LOCK)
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
        tags << Tag::CONTRACT if file.path.ends_with?(".cr") && changed.any?(&.matches?(PROMISE))
        api = language.api
        tags << Tag::API if file.path.matches?(CONTRACT) || (api && changed.any?(&.matches?(api)))
        tags.empty? ? [Tag::LOGIC] : tags
      end

      # Whether the hunks of a test check less than before. Examples and assertions are counted over the whole
      # file, so one moved from one hunk to another weakens nothing; a skip or a focus added anywhere does.
      private class Weakening
        @examples : Int32
        @assertions : Int32

        def initialize(file : Diff::FileChange)
          @examples = net(file, EXAMPLE)
          @assertions = net(file, ASSERTION)
        end

        def weakens?(hunk : Diff::Hunk) : Bool
          return true if lines(hunk, Diff::Kind::Add).any?(&.matches?(SKIPS))
          removed = lines(hunk, Diff::Kind::Del)
          (@examples < 0 && removed.any?(&.matches?(EXAMPLE))) || (@assertions < 0 && removed.any?(&.matches?(ASSERTION)))
        end

        # Added minus removed lines that match `pattern`.
        private def net(file : Diff::FileChange, pattern : Regex) : Int32
          file.hunks.sum do |hunk|
            lines(hunk, Diff::Kind::Add).count(&.matches?(pattern)) - lines(hunk, Diff::Kind::Del).count(&.matches?(pattern))
          end
        end

        private def lines(hunk : Diff::Hunk, kind : Diff::Kind) : Array(String)
          hunk.lines.compact_map { |line| line.kind == kind ? line.text : nil }
        end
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
