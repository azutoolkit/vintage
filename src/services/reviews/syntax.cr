module Vintage
  module Reviews
    # Colours code in a diff: comments, strings, numbers and keywords, one line at a time.
    #
    # A diff shows pieces of a file, so nothing here keeps state between lines: a string or a block comment
    # that spans lines is coloured only where a single line makes it certain. When in doubt a byte stays
    # plain. Every delimiter is ASCII, so scanning bytes is safe for UTF-8 text.
    module Syntax
      enum Kind : UInt8
        Plain
        Comment
        String
        Number
        Keyword

        # The CSS class of a piece of this kind (see `.diff .hc` and its neighbours in `vintage.css`).
        def css : ::String?
          case self
          in .plain?   then nil
          in .comment? then "hc"
          in .string?  then "hs"
          in .number?  then "hn"
          in .keyword? then "hk"
          end
        end
      end

      # What the scanner has to know about a language.
      #
      # * `line`: what starts a comment that runs to the end of the line
      # * `block`: `/* ... */` comments
      # * `quotes`: the characters that open and close a string
      # * `chars`: `'x'` is one character (and `'a` on its own is something else, as in Rust)
      # * `keys`: `name:` and `name =` at the start of a line are names worth marking (YAML, TOML)
      class Language
        getter keywords : Set(Bytes)
        getter line : Array(Bytes)
        getter? block : Bool
        getter quotes : Bytes
        getter? chars : Bool
        getter? keys : Bool

        def initialize(keywords : ::String = "", line : Array(::String) = [] of ::String, @block = false,
                       quotes : ::String = %("), @chars = false, @keys = false, fold : Bool = false)
          words = keywords.split
          words += words.map(&.upcase) if fold
          @keywords = words.map(&.to_slice).to_set
          @line = line.map(&.to_slice)
          @quotes = quotes.to_slice
        end
      end

      RUST = Language.new("as async await break const continue crate dyn else enum extern false fn for if impl in let " \
                          "loop match mod move mut pub ref return self Self static struct super trait true type unsafe " \
                          "use where while", line: ["//"], block: true, chars: true)
      SCRIPT = Language.new("as async await break case catch class const continue debugger default delete do else enum " \
                            "export extends false finally for from function if implements import in instanceof " \
                            "interface let new null of private protected public readonly return static super switch " \
                            "this throw true try type typeof undefined var void while yield",
        line: ["//"], block: true, quotes: %("'`))
      GO = Language.new("break case chan const continue default defer else fallthrough false for func go goto if import " \
                        "interface map nil package range return select struct switch true type var",
        line: ["//"], block: true, quotes: %("`), chars: true)
      PYTHON = Language.new("and as assert async await break class continue def del elif else except False finally for " \
                            "from global if import in is lambda None nonlocal not or pass raise return True try while " \
                            "with yield", line: ["#"], quotes: %("'))
      RUBY = Language.new("abstract alias and begin break case class def do else elsif end ensure enum extend false for " \
                          "if in include lib macro module next nil not of or private protected require rescue retry " \
                          "return self struct super then true unless until when while yield",
        line: ["#"], quotes: %("'))
      C_FAMILY = Language.new("abstract as break case catch char class const continue default do double else enum " \
                              "extends false final finally float for fun func if implements import in int interface " \
                              "internal let long namespace new nil null object override package private protected " \
                              "public return short static struct super switch this throw throws true try typedef " \
                              "union unsigned using val var void volatile when where while",
        line: ["//"], block: true, chars: true)
      PROTO = Language.new("bool bytes double enum extend false float import int32 int64 map message oneof option " \
                           "optional package repeated required reserved returns rpc service stream string syntax true " \
                           "uint32 uint64", line: ["//"], block: true, quotes: %("'))
      SHELL = Language.new("case do done elif else esac exit export fi for function if in local return set then unset " \
                           "until while", line: ["#"], quotes: %("'))
      DOCKER = Language.new("ADD ARG AS CMD COPY ENTRYPOINT ENV EXPOSE FROM HEALTHCHECK LABEL RUN USER VOLUME WORKDIR",
        line: ["#"])
      SQL = Language.new("add alter and as begin by commit create default delete drop foreign from group index inner " \
                         "insert into join key left not null on or order outer primary references right select set " \
                         "table unique update values where", line: ["--"], block: true, quotes: "'", fold: true)
      YAML   = Language.new("false null true", line: ["#"], quotes: %("'), keys: true)
      TOML   = Language.new("false true", line: ["#"], quotes: %("'), keys: true)
      JSON   = Language.new("false null true")
      CSS    = Language.new(block: true, quotes: %("'))
      SCSS   = Language.new(line: ["//"], block: true, quotes: %("'))
      ELIXIR = Language.new("alias case cond def defmodule defp do else end false fn if import nil require true use " \
                            "when with", line: ["#"])
      HCL     = Language.new("data false locals module null output provider resource true variable", line: ["#", "//"], block: true)
      MAKE    = Language.new(line: ["#"], quotes: "")
      COMMENT = Language.new(line: ["#"], quotes: "")

      BY_EXTENSION = {
        "rs" => RUST,
        "ts" => SCRIPT, "tsx" => SCRIPT, "js" => SCRIPT, "jsx" => SCRIPT, "mjs" => SCRIPT, "cjs" => SCRIPT,
        "go" => GO,
        "py" => PYTHON,
        "rb" => RUBY, "cr" => RUBY, "rake" => RUBY, "gemspec" => RUBY,
        "c" => C_FAMILY, "h" => C_FAMILY, "cc" => C_FAMILY, "cpp" => C_FAMILY, "hpp" => C_FAMILY, "java" => C_FAMILY,
        "kt" => C_FAMILY, "kts" => C_FAMILY, "cs" => C_FAMILY, "swift" => C_FAMILY, "scala" => C_FAMILY,
        "dart" => C_FAMILY, "php" => C_FAMILY,
        "proto" => PROTO,
        "sh" => SHELL, "bash" => SHELL, "zsh" => SHELL,
        "sql" => SQL,
        "yml" => YAML, "yaml" => YAML,
        "toml" => TOML,
        "json" => JSON,
        "css" => CSS, "scss" => SCSS,
        "ex" => ELIXIR, "exs" => ELIXIR,
        "tf" => HCL, "hcl" => HCL,
        "mk" => MAKE,
        "conf" => COMMENT, "ini" => COMMENT, "env" => COMMENT,
      }

      BY_NAME = {
        "Dockerfile" => DOCKER, "Makefile" => MAKE, "Gemfile" => RUBY, "Rakefile" => RUBY,
        ".gitignore" => COMMENT, ".dockerignore" => COMMENT, ".env.example" => COMMENT,
      }

      # The language of the file at `path`, nil when its code is shown as it is.
      def self.language(path : ::String) : Language?
        name = path.rpartition('/').last
        BY_NAME[name]? || BY_EXTENSION[name.rpartition('.').last.downcase]?
      end

      # Yields every piece of `bytes` in order as `start, stop, kind`; together the pieces are the whole line.
      def self.scan(bytes : Bytes, language : Language, & : Int32, Int32, Kind ->) : Nil
        size = bytes.size
        if language.block? && javadoc?(bytes)
          yield 0, size, Kind::Comment
          return
        end
        named, at = language.keys? ? key(bytes) : {0, 0}
        yield 0, named, Kind::Plain if at > named && named > 0
        yield named, at, Kind::Keyword if at > named
        plain = at
        while at < size
          byte = bytes[at]
          stop = at
          kind = Kind::Plain
          if comment?(bytes, at, language)
            stop, kind = size, Kind::Comment
          elsif language.block? && byte === '/' && bytes[at + 1]? === '*'
            stop, kind = block_end(bytes, at + 2), Kind::Comment
          elsif language.quotes.includes?(byte) && (closing = string_end(bytes, at))
            stop, kind = closing, Kind::String
          elsif language.chars? && byte === '\'' && (closing = char_end(bytes, at))
            stop, kind = closing, Kind::String
          elsif digit?(byte)
            stop, kind = number_end(bytes, at), Kind::Number
          elsif word?(byte)
            stop = word_end(bytes, at)
            kind = Kind::Keyword if language.keywords.includes?(bytes[at, stop - at])
          end
          if kind.plain?
            at = stop > at ? stop : at + 1
          else
            yield plain, at, Kind::Plain if at > plain
            yield at, stop, kind
            plain = at = stop
          end
        end
        yield plain, size, Kind::Plain if size > plain
      end

      def self.word?(byte : UInt8) : Bool
        byte >= 0x80 || byte === '_' || ('a'.ord <= byte <= 'z'.ord) || ('A'.ord <= byte <= 'Z'.ord) || digit?(byte)
      end

      private def self.digit?(byte : UInt8) : Bool
        '0'.ord <= byte <= '9'.ord
      end

      private def self.space?(byte : UInt8) : Bool
        byte === ' ' || byte === '\t'
      end

      # A line inside a `/** ... */` block: " * text", " *" or " */".
      private def self.javadoc?(bytes : Bytes) : Bool
        at = 0
        while at < bytes.size && space?(bytes[at])
          at += 1
        end
        return false unless bytes[at]? === '*'
        after = bytes[at + 1]?
        after.nil? || space?(after) || after === '/'
      end

      # A comment marker counts at the start of a line or after a blank, so `$#` and `a#b` stay code.
      private def self.comment?(bytes : Bytes, at : Int32, language : Language) : Bool
        language.line.any? do |marker|
          next false unless bytes[at, {marker.size, bytes.size - at}.min] == marker
          marker.size > 1 || at == 0 || space?(bytes[at - 1])
        end
      end

      private def self.block_end(bytes : Bytes, from : Int32) : Int32
        at = from
        while at + 1 < bytes.size
          return at + 2 if bytes[at] === '*' && bytes[at + 1] === '/'
          at += 1
        end
        bytes.size
      end

      # Where the string opened at `at` ends, nil when it does not close on this line (then it is not coloured:
      # an apostrophe in prose is far more common than a string left open).
      private def self.string_end(bytes : Bytes, at : Int32) : Int32?
        quote = bytes[at]
        index = at + 1
        while index < bytes.size
          byte = bytes[index]
          if byte === '\\'
            index += 2
          elsif byte == quote
            return index + 1
          else
            index += 1
          end
        end
        nil
      end

      # 'x', '\n' or '\u{1F600}': a quote that closes within a few bytes. `'a` (a Rust lifetime) is not one.
      private def self.char_end(bytes : Bytes, at : Int32) : Int32?
        escaped = bytes[at + 1]? === '\\'
        limit = {bytes.size, at + (escaped ? 12 : 6)}.min
        index = escaped ? at + 3 : at + 2
        while index < limit
          return index + 1 if bytes[index] === '\''
          return nil unless escaped || bytes[index] >= 0x80
          index += 1
        end
        nil
      end

      private def self.number_end(bytes : Bytes, at : Int32) : Int32
        index = at + 1
        while index < bytes.size
          byte = bytes[index]
          if word?(byte) && byte < 0x80
            index += 1
          elsif byte === '.' && (after = bytes[index + 1]?) && digit?(after)
            index += 1
          else
            break
          end
        end
        index
      end

      private def self.word_end(bytes : Bytes, at : Int32) : Int32
        index = at + 1
        while index < bytes.size && word?(bytes[index])
          index += 1
        end
        index
      end

      # Where a `name:` or `name =` at the start of the line begins and ends (`{0, 0}` when there is none);
      # a `[section]` line counts whole.
      private def self.key(bytes : Bytes) : {Int32, Int32}
        at = 0
        while at < bytes.size && space?(bytes[at])
          at += 1
        end
        if bytes[at]? === '-' && (after = bytes[at + 1]?) && space?(after)
          at += 2
        end
        start = at
        return {start, bytes.size} if bytes[at]? === '[' && bytes.last === ']' && !bytes.includes?('"'.ord.to_u8) && !bytes.includes?(','.ord.to_u8)
        while at < bytes.size && (word?(bytes[at]) || bytes[at] === '-' || bytes[at] === '.')
          at += 1
        end
        return {0, 0} if at == start
        rest = at
        while rest < bytes.size && space?(bytes[rest])
          rest += 1
        end
        following = bytes[rest]?
        return {start, at} if following === '=' && bytes[rest + 1]? != '='.ord.to_u8
        return {start, at} if following === ':' && rest == at && ((after = bytes[at + 1]?).nil? || space?(after))
        {0, 0}
      end
    end
  end
end
