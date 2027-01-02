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
      # The branch GitHub Pages publishes a site from. It collects every build of the site, which can be many times the
      # size of the code, and nobody reviews it: it stays out of a mirror unless the repository or an open review needs it.
      SITE = "gh-pages"
      # A patch larger than this is not parsed; the files are listed without their lines.
      PATCH_LIMIT = 24 * 1024 * 1024

      # Files larger than this are copied as they are when a pack is written or received, not held in memory. Only for
      # those commands: anywhere else Git would call such a file binary and show no diff of it.
      STREAMED = ["-c", "core.bigFileThreshold=2m"]
      # When a mirror is worth repacking. A fetch leaves one pack behind, or loose objects when it brought few.
      MAX_PACKS =   20
      MAX_LOOSE = 5000
      # How long a repack may take, and after how long a file one left unfinished is nobody's any more.
      MAINTENANCE_TIMEOUT = 30.minutes
      ABANDONED           = 2.hours

      getter path : String

      BLAME_LIMIT = 4_194_304

      # One line of a blame: the `line` number in the blamed file, and the commit that last changed it.
      record Blamed, line : Int32, sha : String, author : String, at : Time?, summary : String do
        # Reads `git blame --porcelain`: a header per line (commit, original line, final line), the commit's
        # fields the first time it is named, then the line itself after a tab.
        def self.parse(output : String) : Array(Blamed)
          found = [] of Blamed
          commits = {} of String => {String, Time?, String}
          sha = ""
          line = 0
          author = ""
          at = nil.as(Time?)
          summary = ""
          output.each_line do |text|
            if text.starts_with?('\t')
              commits[sha] ||= {author, at, summary}
              known = commits[sha]
              found << Blamed.new(line, sha, known[0], known[1], known[2]) unless sha.empty?
            elsif match = text.match(/\A([0-9a-f]{40,64}) \d+ (\d+)/)
              sha = match[1]
              line = match[2].to_i
              author, at, summary = commits[sha]? || {"", nil.as(Time?), ""}
            elsif value = text.lchop?("author ")
              author = value
            elsif value = text.lchop?("author-time ")
              at = value.to_i64?.try { |seconds| Time.unix(seconds) }
            elsif value = text.lchop?("summary ")
              summary = value
            end
          end
          found
        end
      end

      # One line `grep` found: a matching line (`match`) or a line next to one.
      record Grepped, path : String, line : Int32, text : String, match : Bool = true do
        # Reads `git grep -n --null` on a commit: `<commit>:<path>\0<line>\0<text>`, groups parted by `--`.
        def self.parse(output : String, sha : String) : Array(Grepped)
          prefix = "#{sha}:"
          output.each_line.compact_map do |row|
            parts = row.split('\0', 3)
            number = parts[1]?.try(&.to_i?)
            path = parts[0].lchop?(prefix)
            path && number && parts.size == 3 ? new(path, number, parts[2]) : nil
          end.to_a
        end
      end

      # `site` says whether the branch `SITE` is needed; it is asked at every fetch.
      def initialize(@path : String, @site : -> Bool = -> { true })
      end

      def self.root : String
        Azu::Env.fetch("VINTAGE_MIRRORS", "data/mirrors")
      end

      def self.for(repository : Repository) : Mirror
        new(File.join(root, "#{repository.id.not_nil!}.git"), -> { site?(repository) })
      end

      private def self.site?(repository : Repository) : Bool
        return true if repository.default_branch == SITE
        open = Review.where(repository_id: repository.id.not_nil!, status: Review::OPEN)
        open.where(base_ref: SITE).exists? || open.where(source_ref: SITE).exists?
      end

      def exists? : Bool
        File.exists?(File.join(path, "HEAD"))
      end

      def ensure! : Nil
        return if exists?
        FileUtils.mkdir_p(path)
        Command.run(["init", "--quiet", "--bare", path])
      end

      # Brings every branch of the remote up to date, but for a `SITE` nobody needs, and drops branches the remote no
      # longer has.
      def fetch(remote : Remote) : Nil
        ensure!
        branches = [HEADS]
        branches << "^refs/heads/#{SITE}" unless @site.call
        exclusively do
          git(STREAMED + ["fetch", "--quiet", "--prune", "--no-tags", "--no-write-fetch-head", "--end-of-options", remote.url] + branches,
            env: remote.env, timeout: 10.minutes)
        end
      end

      # Fetches one commit by its id (a commit that no branch points at any more can still be asked for by id
      # on GitHub). True when the commit is in the mirror afterwards.
      def fetch_commit(remote : Remote, sha : String) : Bool
        return false unless sha.matches?(SHA)
        ensure!
        exclusively do
          Command.ok?(STREAMED + ["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--end-of-options", remote.url, sha],
            dir: path, env: remote.env)
        end
        commit?(sha)
      end

      # Repacks the mirror when enough has piled up in it, and removes what an interrupted repack or fetch left in the
      # pack directory. True when it repacked. Commits no ref reaches are kept for two weeks (Git's default), as when
      # Git did this by itself. Reading and fetching go on meanwhile; a mirror another process is at is left to it.
      def maintain : Bool
        return false unless exists?
        File.open("#{path}.maintenance.lock", "w") do |lock|
          begin
            lock.flock_exclusive(blocking: false)
          rescue IO::Error
            return false
          end
          sweep_abandoned
          return false unless piled_up?
          # `--force`: the lock Git keeps for itself names a process, and outlives a container that was killed.
          git(STREAMED + ["gc", "--quiet", "--force"], timeout: MAINTENANCE_TIMEOUT)
        end
        true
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

      # The outcome of merging two commits without a working tree: the merged tree, or the paths that conflict.
      record Merge, tree : String?, conflicts : Array(String) do
        def clean? : Bool
          !tree.nil?
        end
      end

      # A commit, as `log` and `touching` list them.
      record Commit, sha : String, author : String, at : Time, subject : String do
        FORMAT = "%H%x1f%an%x1f%ct%x1f%s"

        def self.parse(output : String) : Array(Commit)
          output.lines.compact_map do |line|
            fields = line.split('\u001f')
            next unless fields.size == 4 && (seconds = fields[2].to_i64?)
            new(fields[0], fields[1], Time.unix(seconds), fields[3])
          end
        end
      end

      # Merges `theirs` into `ours` in memory (`git merge-tree`), with their merge base as the common ancestor.
      # `base`, when given, is used as the ancestor instead: `merge(head, parent_of(c), base: c)` undoes `c`.
      def merge(ours : String, theirs : String, base : String? = nil) : Merge
        args = ["merge-tree", "--write-tree", "--name-only", "-z", "--no-messages"]
        args << "--merge-base=#{base}" if base
        args << "--end-of-options" << ours << theirs
        fields = git(args, allow: [0, 1]).split('\0').reject(&.empty?)
        tree = fields.shift? || raise Error.new("Git could not merge these commits")
        fields.empty? ? Merge.new(tree, [] of String) : Merge.new(nil, fields.uniq)
      end

      # One side of a file two commits disagree about: its mode and its contents' id.
      record Stage, mode : String, oid : String do
        # A regular file, not a link or a submodule.
        def file? : Bool
          mode.in?("100644", "100755")
        end
      end

      # A path that does not merge, with the file of the common ancestor, of `ours` and of `theirs`; nil where that
      # side has no file of this name.
      record Conflicted, path : String, base : Stage?, ours : Stage?, theirs : Stage?

      # What `merge(ours, theirs)` could not decide, file by file: no files when they merge. `tree` holds everything it
      # did decide; the files listed are in it with conflict markers.
      record Unmerged, tree : String, files : Array(Conflicted)

      def conflicted(ours : String, theirs : String) : Unmerged
        fields = git(["merge-tree", "--write-tree", "-z", "--no-messages", "--end-of-options", ours, theirs], allow: [0, 1]).split('\0')
        tree = fields.first
        raise Error.new("Git could not merge these commits") unless Git.sha?(tree)
        found = {} of String => Hash(String, Stage)
        fields.each do |field|
          entry = field.match(/\A([0-7]{6}) ([0-9a-f]{40,64}) ([123])\t(.+)\z/m) || next
          (found[entry[4]] ||= {} of String => Stage)[entry[3]] = Stage.new(entry[1], entry[2])
        end
        Unmerged.new(tree, found.map { |path, stages| Conflicted.new(path, stages["1"]?, stages["2"]?, stages["3"]?) })
      end

      # The contents of a blob. Raises `TooLarge` past `limit`.
      def blob(oid : String, limit : Int32) : String
        git(["cat-file", "blob", oid], limit: limit)
      end

      # Stores a text and returns its id. Nothing points at it: Git drops it in time unless a tree takes it up.
      def store(text : String) : String
        git(["hash-object", "-w", "--stdin"], input: text).strip
      end

      # Merges three texts, from files of a throwaway directory: `merge-file --object-id` aborts in Git 2.53. Where they conflict, the three versions stand between marker lines of `marker`
      # characters labelled `ours`, `base` and `theirs`.
      def merge_texts(ours : String, base : String, theirs : String, marker : Int32) : String
        folder = File.tempname("vintage-merge")
        Dir.mkdir(folder, 0o700)
        files = {"ours" => ours, "base" => base, "theirs" => theirs}.map do |name, text|
          File.join(folder, name).tap { |file| File.write(file, text) }
        end
        git(["merge-file", "-p", "--diff3", "--marker-size=#{marker}", "-L", "ours", "-L", "base", "-L", "theirs"] + files, allow: (0..127).to_a)
      ensure
        FileUtils.rm_rf(folder) if folder
      end

      # Where two stored texts differ: for each change the first line and the number of lines, old then new.
      def differences(old : String, new : String) : Array({Int32, Int32, Int32, Int32})
        git(["diff", "--unified=0", "--no-color", "--no-ext-diff", "--no-textconv", "--text", old, new]).each_line.compact_map { |line|
          at = line.match(/\A@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/) || next
          {at[1].to_i, at[2]?.try(&.to_i) || 1, at[3].to_i, at[4]?.try(&.to_i) || 1}
        }.to_a
      end

      # The ids of every commit reachable from `to` and not from `from`.
      def reached(from : String, to : String) : Set(String)
        git(["rev-list", "--end-of-options", "#{from}..#{to}"]).each_line.map(&.strip).to_set
      end

      # Those of them that changed `path`, newest first, at most `count`.
      def touching(from : String, to : String, path : String, count : Int32) : Array(Commit)
        Commit.parse(git(["log", "--no-merges", "-n", count.to_s, "--format=#{Commit::FORMAT}", "--end-of-options", "#{from}..#{to}", "--", path]))
      end

      def tree(sha : String) : String
        git(["rev-parse", "--verify", "--quiet", "--end-of-options", "#{sha}^{tree}"]).strip
      end

      # The tree of `base` with `paths` as they are at `head`: what a proof tests without the change. Built in a
      # throwaway index, so the mirror's own state is untouched. Every path must be a file at `head`.
      def overlay(base : String, head : String, paths : Array(String)) : String
        raise Error.new("Not a commit") unless Git.sha?(base) && Git.sha?(head)
        raise Error.new("Not a file path") if paths.empty? || paths.any? { |p| p.empty? || p.starts_with?('-') || p.includes?('\0') }
        entries = git(["ls-tree", "-z", "--end-of-options", head, "--"] + paths).split('\0').reject(&.empty?)
        files = entries.select(&.matches?(/\A100(644|755) blob [0-9a-f]{40,64}\t/))
        unless files.size == paths.size && files.map(&.split('\t', 2).last).sort == paths.sort
          raise Error.new("Not every file is at #{head[0, 7]}")
        end
        index(base, files)
      end

      # `tree` with these texts in place of the files at their paths, which keep their modes. Every path must be a
      # regular file of `tree`.
      def rewrite(tree : String, texts : Hash(String, String)) : String
        raise Error.new("Not a tree") unless Git.sha?(tree)
        return tree if texts.empty?
        modes = git(["ls-tree", "-r", "-z", "--end-of-options", tree], limit: LISTING).split('\0').compact_map { |entry|
          found = entry.match(/\A(100644|100755) blob [0-9a-f]{40,64}\t(.+)\z/m)
          {found[2], found[1]} if found && texts.has_key?(found[2])
        }.to_h
        raise Error.new("Not every file is in the merged tree") unless modes.size == texts.size
        index(tree, texts.map { |path, text| "#{modes[path]} blob #{store(text)}\t#{path}" })
      end

      # The most `ls-tree` prints for a whole repository.
      LISTING = 64 * 1024 * 1024

      # Writes the tree of `base` with these entries (`<mode> blob <id>\t<path>`) in a throwaway index.
      private def index(base : String, entries : Array(String)) : String
        # Absolute: git runs inside the mirror, so a relative mirror path would be read from there twice.
        index = File.expand_path(File.tempname("overlay", ".index", dir: path))
        env = {"GIT_INDEX_FILE" => index}
        begin
          git(["read-tree", base], env: env)
          git(["update-index", "-z", "--index-info"], env: env, input: entries.join('\0') + "\0")
          git(["write-tree"], env: env).strip
        ensure
          File.delete?(index)
        end
      end

      # The first parent of a commit; nil for a commit without one.
      def parent(sha : String) : String?
        resolve("#{sha}^")
      end

      # Writes a commit with this tree and these parents and returns its id. Nothing points at it yet.
      def commit_tree(tree : String, parents : Array(String), message : String, author : String, email : String,
                      at : Time = Time.utc) : String
        stamp = at.to_rfc3339
        env = {
          "GIT_AUTHOR_NAME" => author, "GIT_AUTHOR_EMAIL" => email, "GIT_AUTHOR_DATE" => stamp,
          "GIT_COMMITTER_NAME" => "Vintage", "GIT_COMMITTER_EMAIL" => "vintage@users.noreply.github.com",
          "GIT_COMMITTER_DATE" => stamp,
        }
        args = ["commit-tree", tree]
        parents.each { |parent| args << "-p" << parent }
        git(args, env: env, input: message).strip
      end

      # Moves `branch` on the remote from `expect` to `sha`. This is the compare-and-swap a landing ends with. False when
      # the branch is no longer at `expect`. Raises `Refused` when the remote will not have the commit, another `Error`
      # when the push did not get through.
      def push(remote : Remote, sha : String, branch : String, expect : String) : Bool
        raise Error.new("Not a branch name: #{branch}") unless Git.branch?(branch)
        raise Error.new("Not a commit") unless Git.sha?(sha) && Git.sha?(expect)
        ref = "refs/heads/#{branch}"
        git(["push", "--quiet", "--force-with-lease=#{ref}:#{expect}", "--end-of-options", remote.url, "#{sha}:#{ref}"], env: remote.env)
        true
      rescue ex : Error
        return false if ex.detail.matches?(/^\s*! \[rejected\]/m)
        reason = Refused.reason(ex.detail)
        raise reason ? Refused.new(reason, ex.detail) : ex
      end

      # Moves an author's branch, as `push` does, to a `sha` that follows from `expect`.
      def advance(remote : Remote, sha : String, branch : String, expect : String) : Bool
        raise Error.new("Not an author's branch: #{branch}") if branch.starts_with?("vintage/")
        push(remote, sha, branch, expect)
      end

      # Points a branch Vintage owns (`vintage/...`) at `sha` on the remote, whatever it pointed at before. Raises
      # `Refused` when the remote will not have the commit, another `Error` when the push did not get through.
      def publish(remote : Remote, sha : String, branch : String) : Nil
        raise Error.new("Not a branch Vintage owns: #{branch}") unless branch.starts_with?("vintage/") && Git.branch?(branch) && sha.matches?(SHA)
        git(["push", "--quiet", "--force", "--end-of-options", remote.url, "#{sha}:refs/heads/#{branch}"], env: remote.env)
      rescue ex : Error
        reason = Refused.reason(ex.detail)
        raise reason ? Refused.new(reason, ex.detail) : ex
      end

      # Removes a branch Vintage owns from the remote. A branch that is already gone is fine.
      def unpublish(remote : Remote, branch : String) : Nil
        return unless branch.starts_with?("vintage/") && Git.branch?(branch)
        Command.ok?(["push", "--quiet", "--end-of-options", remote.url, ":refs/heads/#{branch}"], dir: path, env: remote.env)
      end

      # Who last changed each line of `path` as it is in commit `sha`, for the inclusive line `ranges`. Empty
      # when the file is not there, is not text, or a range is past its end.
      def blame(sha : String, path : String, ranges : Array({Int32, Int32})) : Array(Blamed)
        return [] of Blamed unless Git.sha?(sha) && !path.empty? && !path.starts_with?('-') && !path.includes?('\0')
        ranges = ranges.select { |from, to| from >= 1 && to >= from }
        return [] of Blamed if ranges.empty?
        args = ["blame", "--porcelain"]
        ranges.each { |from, to| args << "-L" << "#{from},#{to}" }
        output = git(args + [sha, "--", path], allow: [0, 128], limit: BLAME_LIMIT)
        Blamed.parse(output)
      end

      # The lines of the files at commit `sha` that match `pattern`, each with one line before and after it.
      # `pattern` is searched as it is written unless `regex` (an extended regular expression); `glob` keeps
      # the search to matching paths. At most `per_file` matching lines are taken from one file. Raises
      # `BadPattern` for an expression Git cannot read, `TooLarge` past `limit` bytes.
      def grep(sha : String, pattern : String, regex : Bool = false, ignore_case : Bool = true, word : Bool = false,
               glob : String = "", per_file : Int32 = 50, timeout : Time::Span = 5.seconds, limit : Int32 = 1_048_576) : Array(Grepped)
        return [] of Grepped unless Git.sha?(sha) && !pattern.empty? && !pattern.includes?('\0') && !pattern.includes?('\n')
        return [] of Grepped unless Mirror.glob?(glob)
        args = ["grep", "-n", "-I", "--null", "--full-name", regex ? "-E" : "-F", "--max-count", per_file.to_s]
        args << "-i" if ignore_case
        args << "-w" if word
        tail = ["-e", pattern, sha, "--"]
        tail << glob unless glob.empty?
        # Every other command reads a path literally; here the one path is a glob, checked by `glob?`.
        env = {"GIT_LITERAL_PATHSPECS" => "0", "GIT_GLOB_PATHSPECS" => "1"}
        matched = git(args + tail, env: env, allow: [0, 1], timeout: timeout, limit: limit)
        return [] of Grepped if matched.empty?
        hits = Grepped.parse(matched, sha).map { |row| {row.path, row.line} }.to_set
        Grepped.parse(git(args + ["-C", "1"] + tail, env: env, allow: [0, 1], timeout: timeout, limit: limit), sha).map do |row|
          row.copy_with(match: hits.includes?({row.path, row.line}))
        end
      rescue ex : Error
        raise ex if ex.is_a?(TooLarge) || !regex || !ex.detail.includes?("-e option")
        raise BadPattern.new("That is not a valid regular expression", ex.detail)
      end

      # Whether `glob` can be a path filter: empty, or a pattern that cannot be read as an option or as
      # pathspec magic.
      def self.glob?(glob : String) : Bool
        glob.empty? || !(glob.starts_with?('-') || glob.starts_with?(':') || glob.includes?('\0') || glob.includes?('\n') || glob.bytesize > 300)
      end

      # The last `count` commits reachable from `sha` along first parents, newest first.
      def log(sha : String, count : Int32 = 12) : Array(Commit)
        return [] of Commit unless sha.matches?(SHA)
        Commit.parse(git(["log", "--first-parent", "-n", count.to_s, "--format=#{Commit::FORMAT}", "--end-of-options", sha]))
      end

      # The commits after `from` up to and including `to`, oldest first (first parents only).
      def between(from : String, to : String) : Array(String)
        return [] of String unless from.matches?(SHA) && to.matches?(SHA)
        git(["rev-list", "--first-parent", "--reverse", "--end-of-options", "#{from}..#{to}"]).lines.map(&.strip).reject(&.empty?)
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
                      allow : Array(Int32) = [0], input : String? = nil) : String
        raise Error.new("This repository has not been fetched yet") unless exists?
        Command.run(args, dir: path, env: env, timeout: timeout, limit: limit, allow: allow, input: input)
      end

      private def piled_up? : Bool
        counts = git(["count-objects", "-v"]).lines.to_h do |line|
          name, _, number = line.partition(": ")
          {name, number.to_i64? || 0_i64}
        end
        counts.fetch("packs", 0_i64) > MAX_PACKS || counts.fetch("count", 0_i64) > MAX_LOOSE
      end

      # A finished pack is named `pack-...`; `tmp_...` and `.tmp-...` are packs being written.
      private def sweep_abandoned : Nil
        packs = File.join(path, "objects", "pack")
        Dir.each_child(packs) do |name|
          next unless name.starts_with?("tmp_") || name.starts_with?(".tmp-")
          file = File.join(packs, name)
          written = File.info?(file).try(&.modification_time) || next
          File.delete?(file) if written < Time.utc - ABANDONED
        end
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
