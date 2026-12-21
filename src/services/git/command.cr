module Vintage
  # Everything Vintage does with Git goes through here: the `git` program, started with an argument array (never a
  # shell), a clean environment, a time limit and a cap on what it may print.
  module Git
    # Git said no, took too long or printed more than the caller allows. `message` is safe to show a person;
    # `detail` (Git's own words) is for the log.
    class Error < Exception
      getter detail : String

      def initialize(message : String, @detail : String = "")
        super(message)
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

      # Runs `git <args>` in `dir` and returns what it printed. Raises `Git::Error` when Git exits with anything
      # but 0 (or one of `allow`), `TooLarge` past `limit` bytes.
      def self.run(args : Array(String), dir : String? = nil, env : Hash(String, String) = {} of String => String,
                   timeout : Time::Span = DEFAULT_TIMEOUT, limit : Int32 = DEFAULT_LIMIT, allow : Array(Int32) = [0],
                   input : String? = nil) : String
        code, output, errors, overflow, timed_out = execute(args, dir, env, timeout, limit, input)
        raise Error.new("Git took longer than #{timeout.total_seconds.to_i} seconds", args.first? || "") if timed_out
        raise TooLarge.new("Git printed more than #{limit} bytes", args.first? || "") if overflow
        raise Error.new("Git could not do this", errors.strip[0, 2000]) unless allow.includes?(code)
        output
      end

      # The same, answering whether Git exited with 0.
      def self.ok?(args : Array(String), dir : String? = nil, env : Hash(String, String) = {} of String => String) : Bool
        code, _, _, _, timed_out = execute(args, dir, env, DEFAULT_TIMEOUT, DEFAULT_LIMIT, nil)
        code == 0 && !timed_out
      end

      private def self.execute(args, dir, env, deadline, limit, input) : {Int32, String, String, Bool, Bool}
        process = Process.new(GIT, args, env: base_env.merge(env), clear_env: true, chdir: dir,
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
        errors = String::Builder.new
        spawn { errors << process.error.gets_to_end rescue nil }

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
        status = process.wait
        done.send(nil)
        Fiber.yield
        {status.exit_code? || -1, output.to_s, errors.to_s, overflow, timed_out}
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
