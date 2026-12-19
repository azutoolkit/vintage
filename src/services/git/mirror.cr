require "file_utils"

module Vintage
  module Git
    # A bare copy of one repository on the mirror volume, shared by the web and worker processes. All code
    # Vintage shows or merges is read from here, never through the GitHub API.
    #
    # `refs/heads/*` follows the remote's branches. Vintage's own refs live under `refs/vintage/` (one per
    # revision), so a commit a review shows is never garbage-collected after its branch is deleted or rewritten.
    class Mirror
      HEADS = "+refs/heads/*:refs/heads/*"
      # A patch larger than this is not parsed; the files are listed without their lines.
      PATCH_LIMIT = 24 * 1024 * 1024

      getter path : String

      def initialize(@path : String)
      end

      def self.root : String
        Azu::Env.fetch("VINTAGE_MIRRORS", "data/mirrors")
      end

      def self.for(repository : Repository) : Mirror
        new(File.join(root, "#{repository.id.not_nil!}.git"))
      end

      def exists? : Bool
        File.exists?(File.join(path, "HEAD"))
      end

      def ensure! : Nil
        return if exists?
        FileUtils.mkdir_p(path)
        Command.run(["init", "--quiet", "--bare", path])
      end

      # Brings every branch of the remote up to date and drops branches the remote no longer has.
      def fetch(remote : Remote) : Nil
        ensure!
        exclusively do
          git(["fetch", "--quiet", "--prune", "--no-tags", "--no-write-fetch-head", "--end-of-options", remote.url, HEADS],
            env: remote.env, timeout: 10.minutes)
        end
      end

      # Fetches one commit by its id (a commit that no branch points at any more can still be asked for by id
      # on GitHub). True when the commit is in the mirror afterwards.
      def fetch_commit(remote : Remote, sha : String) : Bool
        return false unless sha.matches?(SHA)
        ensure!
        exclusively do
          Command.ok?(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--end-of-options", remote.url, sha],
            dir: path, env: remote.env)
        end
        commit?(sha)
      end

      # The full commit id a branch points at.
      def branch(name : String) : String?
        return unless Git.branch?(name)
        resolve("refs/heads/#{name}")
      end

      # The full id of the commit `sha` (a full or abbreviated id) names, when the mirror has it.
      def commit(sha : String) : String?
        return unless Git.sha?(sha)
        resolve(sha)
      end

      def commit?(sha : String) : Bool
        !commit(sha).nil?
      end

      def merge_base(one : String, other : String) : String?
        output = git(["merge-base", "--end-of-options", one, other], allow: [0, 1]).strip
        output.empty? ? nil : output
      end

      # Keeps `sha` reachable under `refs/vintage/<name>`.
      def pin(name : String, sha : String) : Nil
        raise Error.new("Not a ref Vintage owns: #{name}") unless Git.branch?(name)
        git(["update-ref", "--end-of-options", "refs/vintage/#{name}", sha])
      end

      # The text of the regular file at `path` in commit `sha`; nil when there is none. Raises `TooLarge` past `limit`.
      def file(sha : String, path : String, limit : Int32 = 65_536) : String?
        return unless Git.sha?(sha) && !path.empty? && !path.starts_with?('-') && !path.includes?('\0')
        entry = git(["ls-tree", "-z", "--end-of-options", sha, "--", path]).split('\0').first?
        return unless entry && entry.matches?(/\A100(644|755) blob [0-9a-f]{40,64}\t/)
        git(["cat-file", "blob", entry.split('\t').first.split(' ').last], limit: limit)
      end

      # What changed between two commits: `--raw` and `--numstat` records, NUL-separated (see `Diff::Listing`).
      def diff_listing(base : String, head : String, paths : Array(String) = [] of String) : String
        git(diff_args(["--raw", "--numstat", "-z"], base, head, paths))
      end

      # The same change as a patch. Raises `TooLarge` past `limit`.
      def diff_patch(base : String, head : String, paths : Array(String) = [] of String, limit : Int32 = PATCH_LIMIT) : String
        git(diff_args(["--patch"], base, head, paths), limit: limit)
      end

      private def diff_args(format : Array(String), base : String, head : String, paths : Array(String)) : Array(String)
        args = ["-c", "core.quotepath=off", "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--full-index",
                "--find-renames", "--find-copies", "--unified=3", "--src-prefix=a/", "--dst-prefix=b/"]
        args.concat(format)
        args << "--end-of-options" << base << head
        args << "--" unless paths.empty?
        args.concat(paths)
      end

      private def resolve(revision : String) : String?
        output = git(["rev-parse", "--verify", "--quiet", "--end-of-options", "#{revision}^{commit}"], allow: [0, 1]).strip
        output.matches?(SHA) ? output : nil
      end

      private def git(args : Array(String), env : Hash(String, String) = {} of String => String,
                      timeout : Time::Span = Command::DEFAULT_TIMEOUT, limit : Int32 = Command::DEFAULT_LIMIT,
                      allow : Array(Int32) = [0]) : String
        raise Error.new("This repository has not been fetched yet") unless exists?
        Command.run(args, dir: path, env: env, timeout: timeout, limit: limit, allow: allow)
      end

      # One fetch into a mirror at a time, across processes on the volume.
      private def exclusively(&)
        File.open("#{path}.lock", "w") do |lock|
          lock.flock_exclusive { yield }
        end
      end
    end
  end
end
