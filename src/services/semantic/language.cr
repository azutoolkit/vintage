module Vintage
  module Semantic
    # What the classifier knows about a file from its name: how comments are written, whether indentation
    # carries meaning, and what a line that declares something public looks like.
    record Language, line : Array(String) = [] of String, block : {String, String}? = nil, api : Regex? = nil,
      indent : Bool = false, prose : Bool = false do
      C_BLOCK = {"/*", "*/"}
      MARKUP  = {"<!--", "-->"}

      C_LIKE = new(["//"], C_BLOCK)
      HASH   = new(["#"])
      PLAIN  = new

      RUST   = new(["//"], C_BLOCK, /^\s*pub\s+(?!\()(?:(?:async|const|unsafe|extern(?:\s+"[^"]*")?)\s+)*(?:fn|struct|enum|trait|type|const|static|mod|use|union)\b|^\s*pub\s+\w+\s*:/)
      SCRIPT = new(["//"], C_BLOCK, /^\s*export\s|^\s*module\.exports\b|^\s*exports\./)
      GO     = new(["//"], C_BLOCK, /^(?:func\s+(?:\([^)]*\)\s*)?[A-Z]|type\s+[A-Z]|var\s+[A-Z]|const\s+[A-Z])/)
      JVM    = new(["//"], C_BLOCK, /^\s*(?:public|open)\s/)
      PYTHON = new(["#"], nil, /^(?:async\s+)?(?:def|class)\s+[A-Za-z]/, indent: true)

      BY_EXTENSION = {
        "rs" => RUST, "go" => GO, "py" => PYTHON, "pyi" => PYTHON,
        "ts" => SCRIPT, "tsx" => SCRIPT, "js" => SCRIPT, "jsx" => SCRIPT, "mjs" => SCRIPT, "cjs" => SCRIPT, "mts" => SCRIPT,
        "java" => JVM, "kt" => JVM, "kts" => JVM, "scala" => JVM, "cs" => JVM, "swift" => JVM, "dart" => JVM, "groovy" => JVM,
        "php" => new(["//", "#"], C_BLOCK, /^\s*public\s/),
        "c" => C_LIKE, "h" => C_LIKE, "cc" => C_LIKE, "cpp" => C_LIKE, "hpp" => C_LIKE, "m" => C_LIKE, "mm" => C_LIKE,
        "css" => new(block: C_BLOCK), "scss" => C_LIKE, "less" => C_LIKE, "proto" => C_LIKE, "zig" => new(["//"]),
        "tf" => new(["#", "//"], C_BLOCK), "hcl" => new(["#", "//"], C_BLOCK),
        "rb" => HASH, "cr" => HASH, "sh" => HASH, "bash" => HASH, "zsh" => HASH, "fish" => HASH, "pl" => HASH,
        "ex" => HASH, "exs" => HASH, "r" => HASH, "graphql" => HASH, "gql" => HASH, "nix" => HASH, "ps1" => HASH,
        "yml" => new(["#"], indent: true), "yaml" => new(["#"], indent: true), "mk" => new(["#"], indent: true),
        "toml" => HASH, "ini" => new(["#", ";"]), "cfg" => new(["#", ";"]), "conf" => HASH, "properties" => new(["#", "!"]),
        "sql" => new(["--"], C_BLOCK), "lua" => new(["--"]), "hs" => new(["--"], indent: true), "elm" => new(["--"], indent: true),
        "html" => new(block: MARKUP), "htm" => new(block: MARKUP), "xml" => new(block: MARKUP), "svg" => new(block: MARKUP),
        "vue" => new(block: MARKUP), "jinja" => new(block: {"{#", "#}"}),
        "md" => new(prose: true), "markdown" => new(prose: true), "mdx" => new(prose: true), "rst" => new(prose: true),
        "txt" => new(prose: true), "adoc" => new(prose: true),
      }

      BY_NAME = {
        "Makefile" => new(["#"], indent: true), "Dockerfile" => HASH, "Gemfile" => HASH, "Rakefile" => HASH,
        "Justfile" => HASH, "CODEOWNERS" => HASH, ".gitignore" => HASH, ".dockerignore" => HASH,
        "LICENSE" => new(prose: true), "NOTICE" => new(prose: true), "AUTHORS" => new(prose: true),
      }

      def self.for(path : String) : Language
        name = File.basename(path)
        BY_NAME[name]? || BY_EXTENSION[File.extname(name).lchop('.').downcase]? || PLAIN
      end
    end
  end
end
