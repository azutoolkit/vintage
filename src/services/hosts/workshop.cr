require "file_utils"

module Vintage
  module Hosts
    # Writes commits into a bare repository of the `Local` host, without a working tree. The specs and the
    # development seed build their repositories with it; nothing in a deployed Vintage calls it.
    class Workshop
      getter path : String

      def initialize(@path : String)
        return if File.exists?(File.join(path, "HEAD"))
        FileUtils.mkdir_p(path)
        Git::Command.run(["init", "--quiet", "--bare", "--initial-branch=main", path])
      end

      def self.for(host : Local, repository : Repository) : Workshop
        new(host.path(repository))
      end

      # Commits `files` (path => content, nil to delete the file) on `branch` and returns the commit id.
      # A branch that does not exist yet starts at `from` (another branch), or with no history.
      def commit(branch : String, message : String, files : Hash(String, String?), from : String? = nil,
                 author : String = "dev", at : Time = Time.utc) : String
        parent = tip(branch) || from.try { |start| tip(start) }
        index = File.tempname("vintage-index")
        env = {"GIT_INDEX_FILE" => index}
        begin
          git(["read-tree", parent], env) if parent
          files.each do |file, content|
            if content
              blob = git(["hash-object", "-w", "--stdin"], input: content).strip
              git(["update-index", "--add", "--cacheinfo", "100644,#{blob},#{file}"], env)
            else
              # Mode 0 removes the entry; the form that needs no working tree.
              git(["update-index", "-z", "--index-info"], env, input: "0 #{"0" * 40}\t#{file}\0")
            end
          end
          tree = git(["write-tree"], env).strip
        ensure
          File.delete?(index)
        end

        stamp = at.to_rfc3339
        identity = {
          "GIT_AUTHOR_NAME" => author, "GIT_AUTHOR_EMAIL" => "#{author}@example.test", "GIT_AUTHOR_DATE" => stamp,
          "GIT_COMMITTER_NAME" => author, "GIT_COMMITTER_EMAIL" => "#{author}@example.test", "GIT_COMMITTER_DATE" => stamp,
        }
        args = ["commit-tree", tree, "-m", message]
        args << "-p" << parent if parent
        commit = git(args, identity).strip
        git(["update-ref", "refs/heads/#{branch}", commit])
        commit
      end

      def tip(branch : String) : String?
        output = Git::Command.run(["rev-parse", "--verify", "--quiet", "refs/heads/#{branch}"], dir: path, allow: [0, 1]).strip
        output.empty? ? nil : output
      end

      def delete_branch(branch : String) : Nil
        git(["update-ref", "-d", "refs/heads/#{branch}"])
      end

      private def git(args : Array(String), env : Hash(String, String) = {} of String => String, input : String? = nil) : String
        Git::Command.run(args, dir: path, env: env, input: input)
      end
    end
  end
end
