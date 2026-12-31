require "base64"

module Vintage
  # Everything Vintage does with Git goes through here: the `git` program, started with an argument array (never a
  # shell), a clean environment, a time limit and a cap on what it may print.
  module Git
    # Git said no, took too long or printed more than the caller allows. `message` is safe to show a person;
    # `detail` (Git's own words, with every credential taken out by `Command`) is for the log.
    class Error < Exception
      getter detail : String

      def initialize(message : String, @detail : String = "")
        super(message)
      end

      # The message and Git's own words on one line, for a log entry.
      def logged : String
        words = detail.gsub(/[\s[:cntrl:]]+/, " ").strip
        words.empty? ? message.to_s : "#{message}: #{words}"
      end
    end

    # The other side read the push and said no to what is in it (a rule, a hook, a permission the content needs):
    # the same push is refused again. `reason` is what it answered. Not a lost connection or a host in trouble.
    class Refused < Error
      getter reason : String

      # ` ! [remote rejected] <commit> -> <branch> (<reason>)`, in what `git push` prints.
      REJECTED = /^\s*! \[remote rejected\] [^\n]*? \(([^\n]+)\)[ \t]*$/m
      DECISION = /\b(?:refusing|refused|declined|denied|protected|violations?)\b/i
      # What a host that could not finish answers in the same place: worth another try, nobody's fault.
      TROUBLE = /internal|server error|unpacker error|failed to|cannot lock|unable to|missing necessary objects|time[d -]*out|tempora|unavailable|try again/i

      def initialize(@reason : String, detail : String)
        super("The Git host refused the push", detail)
      end

      # The reason of a refusal in Git's words; nil when they tell of anything else.
      def self.reason(detail : String) : String?
        reason = detail.match(REJECTED).try(&.[1]) || return
        reason if reason.matches?(DECISION) || !reason.matches?(TROUBLE)
      end
    end

    # The output was cut off at the caller's limit.
    class TooLarge < Error
    end

    # A search pattern Git could not read.
    class BadPattern < Error
    end

    # Where a repository is fetched from, and the environment that authenticates the fetch. A token travels
    # in the environment (an HTTP header Git adds), never in the address or the argument list.
    record Remote, url : String, env : Hash(String, String) = {} of String => String

    SHA    = /\A[0-9a-f]{40}\z/
    PREFIX = /\A[0-9a-f]{7,40}\z/

    # A branch name Vintage is willing to hand to Git: what `git check-ref-format` accepts for a branch,
    # without the forms that Git would read as an option or a revision expression.
    def self.branch?(name : String) : Bool
      return false if name.empty? || name.bytesize > 255
      return false if name.starts_with?('-') || name.starts_with?('/') || name.ends_with?('/') || name.ends_with?('.')
      return false if name.ends_with?(".lock") || name.includes?("..") || name.includes?("//") || name.includes?("@{")
      return false if name == "@" || name.includes?("/.")
      return false if name.starts_with?('.')
      name.each_char.all? { |char| char.ord > 0x20 && char.ord != 0x7f && !char.in?('~', '^', ':', '?', '*', '[', '\\') }
    end

    def self.sha?(text : String) : Bool
      text.matches?(PREFIX)
    end

    module Command
      DEFAULT_TIMEOUT = 2.minutes
      DEFAULT_LIMIT   = 64 * 1024 * 1024
      GIT             = ENV.fetch("VINTAGE_GIT", "git")
      # What every Git program Vintage starts is held to, whatever the size of the repository. Git's own defaults use a
      # thread per processor and as much memory as it takes, and a fetch starts a repack by itself once a mirror has
      # collected enough packs: in a small container that ends the container, and the next fetch starts it again.
      # `Mirror#maintain` does that work instead. Given as arguments, because `Remote#env` carries its credential in
      # `GIT_CONFIG_COUNT`, which can be set only once.
      BOUNDS = %w[gc.auto=0 maintenance.auto=false pack.threads=1 pack.windowMemory=16m pack.deltaCacheSize=16m
        core.deltaBaseCacheLimit=16m].flat_map { |setting| ["-c", setting] }
      # How much of what Git printed an error keeps: the end, where Git says what went wrong.
      DETAIL_LIMIT = 2000
      REDACTED     = "[redacted]"
      # Credentials by their shape: an authorization header, GitHub's tokens, a user and password in an address.
      CREDENTIALS = {
        /(authorization:\s*(?:(?:basic|bearer|token)\s+)?)[^\s'"]+/i => "\\1#{REDACTED}",
        /\b(?:gh[a-z]_|github_pat_)[A-Za-z0-9_.\-]+/                 => REDACTED,
        %r{([a-z][a-z0-9+.\-]*://)[^\s/@]+@}i                        => "\\1#{REDACTED}@",
      }

      # Runs `git <args>` in `dir` and returns what it printed. Raises `Git::Error` when Git exits with anything
      # but 0 (or one of `allow`), `TooLarge` past `limit` bytes.
      def self.run(args : Array(String), dir : String? = nil, env : Hash(String, String) = {} of String => String,
                   timeout : Time::Span = DEFAULT_TIMEOUT, limit : Int32 = DEFAULT_LIMIT, allow : Array(Int32) = [0],
                   input : String? = nil) : String
        code, output, errors, overflow, timed_out = execute(args, dir, env, timeout, limit, input)
        raise Error.new("Git took longer than #{timeout.total_seconds.to_i} seconds", args.first? || "") if timed_out
        raise TooLarge.new("Git printed more than #{limit} bytes", args.first? || "") if overflow
        raise Error.new("Git could not do this", detail(errors, env)) unless allow.includes?(code)
        output
      end

      # What Git printed on standard error, fit for a log: no credential the command was given, none by its shape,
      # and the last `DETAIL_LIMIT` characters (cut after the credentials are out, so none is left in part).
      def self.detail(errors : String, env : Hash(String, String) = {} of String => String) : String
        text = errors.scrub
        secrets(env).each { |secret| text = text.gsub(secret, REDACTED) }
        CREDENTIALS.each { |pattern, instead| text = text.gsub(pattern, instead) }
        text = text.strip
        text.size > DETAIL_LIMIT ? text[-DETAIL_LIMIT, DETAIL_LIMIT] : text
      end

      # The credentials in the environment of a command (`Remote#env`): the encoded pair of a Basic header, and the
      # password in it. Longest first, so that none hides part of another.
      private def self.secrets(env : Hash(String, String)) : Array(String)
        env.values.compact_map(&.match(/\Aauthorization:\s*\S+\s+(\S+)/i).try(&.[1])).flat_map do |encoded|
          password = Base64.decode_string(encoded).scrub.split(':', 2)[1]? rescue nil
          [encoded, password].compact.reject(&.empty?)
        end.sort_by! { |secret| -secret.size }
      end

      # The same, answering whether Git exited with 0.
      def self.ok?(args : Array(String), dir : String? = nil, env : Hash(String, String) = {} of String => String) : Bool
        code, _, _, _, timed_out = execute(args, dir, env, DEFAULT_TIMEOUT, DEFAULT_LIMIT, nil)
        code == 0 && !timed_out
      end

      private def self.execute(args, dir, env, deadline, limit, input) : {Int32, String, String, Bool, Bool}
        process = Process.new(GIT, BOUNDS + args, env: base_env.merge(env), clear_env: true, chdir: dir,
          input: input ? Process::Redirect::Pipe : Process::Redirect::Close,
          output: Process::Redirect::Pipe, error: Process::Redirect::Pipe)
        timed_out = false
        done = ::Channel(Nil).new(1)
        spawn do
          select
          when done.receive
          when timeout(deadline)
            timed_out = true
            process.terminate rescue nil
          end
        end

        if input
          spawn do
            process.input.print(input) rescue nil
            process.input.close rescue nil
          end
        end
        errors = ""
        read_errors = ::Channel(Nil).new(1)
        spawn do
          errors = process.error.gets_to_end rescue ""
          read_errors.send(nil)
        end

        output = IO::Memory.new
        overflow = false
        buffer = Bytes.new(64 * 1024)
        while (read = process.output.read(buffer)) > 0
          if output.bytesize + read > limit
            overflow = true
            process.terminate rescue nil
            break
          end
          output.write(buffer[0, read])
        end
        # `wait` closes the pipes: what Git said has to be read first, or an error would have no words. The limit is
        # for a helper that outlives a Git that was stopped.
        select
        when read_errors.receive
        when timeout(5.seconds)
        end
        status = process.wait
        done.send(nil)
        Fiber.yield
        {status.exit_code? || -1, output.to_s, errors, overflow, timed_out}
      end

      # Nothing from the machine's or the user's Git configuration, no prompts, no pager.
      private def self.base_env : Hash(String, String)
        {
          "PATH"                   => ENV.fetch("PATH", "/usr/local/bin:/usr/bin:/bin"),
          "HOME"                   => ENV.fetch("VINTAGE_GIT_HOME", "/nonexistent"),
          "LC_ALL"                 => "C.UTF-8",
          "GIT_CONFIG_NOSYSTEM"    => "1",
          "GIT_CONFIG_GLOBAL"      => "/dev/null",
          "GIT_TERMINAL_PROMPT"    => "0",
          "GIT_ASKPASS"            => "true",
          "GIT_PAGER"              => "cat",
          "GIT_LITERAL_PATHSPECS"  => "1",
          "GIT_OPTIONAL_LOCKS"     => "0",
          "GIT_NO_REPLACE_OBJECTS" => "1",
        }
      end
    end
  end
end
