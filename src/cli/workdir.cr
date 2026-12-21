module Vintage
  module Cli
    # What the Git directory the command runs in says. Git gets argument arrays, never a shell line.
    module Workdir
      def self.repository(dir : String) : String?
        url = git(dir, ["remote", "get-url", "origin"]) || return
        url.match(%r{[:/]([^/:\s]+/[^/\s]+?)(?:\.git)?/?\z}).try(&.[1])
      end

      def self.branch(dir : String) : String?
        git(dir, ["symbolic-ref", "--quiet", "--short", "HEAD"])
      end

      # Pushes the branch to origin, showing Git's own output on `io`.
      def self.push(dir : String, branch : String, io : IO) : Bool
        Process.run("git", ["-C", dir, "push", "origin", "refs/heads/#{branch}"], output: io, error: io).success?
      rescue File::Error | IO::Error
        false
      end

      private def self.git(dir : String, args : Array(String)) : String?
        output = IO::Memory.new
        status = Process.run("git", ["-C", dir] + args, output: output, error: Process::Redirect::Close)
        text = output.to_s.strip
        status.success? && !text.empty? ? text : nil
      rescue File::Error | IO::Error
        nil
      end
    end
  end
end
