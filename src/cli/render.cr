require "json"

module Vintage
  module Cli
    # The API's answers as text a person reads in a terminal. `--json` skips this and prints the answer itself.
    module Render
      def self.show(command : String, doc : JSON::Any, io : IO, err : IO) : Nil
        case command
        when "repos"     then repositories(doc, io)
        when "submit"    then submitted(doc, io)
        when "review"    then review(doc, io)
        when "diff"      then diff(doc, io, err)
        when "conflicts" then conflicts(doc, io, err)
        when "work"      then work(doc, io)
        when "search"    then search(doc, io, err)
        else                  done(doc, io)
        end
      end

      private def self.repositories(doc, io) : Nil
        list(doc, "repositories").each do |repository|
          io << s(repository, "name") << "  " << s(repository, "default_branch")
          io << "  landing off" if repository["landing"]?.try(&.as_bool?) == false
          io << '\n'
        end
      end

      private def self.submitted(doc, io) : Nil
        io.puts s(doc, "message")
        io.puts s(doc, "url")
      end

      private def self.done(doc, io) : Nil
        io.puts s(doc, "message")
        doc["thread"]?.try(&.as_i64?).try { |id| io.puts "Thread #{id}" }
      end

      private def self.review(doc, io) : Nil
        io.puts "#{s(doc, "review")} #{s(doc, "title")}"
        io.puts "#{s(doc, "status")} · #{s(doc, "repository")} · #{s(doc, "base")} <- #{s(doc, "branch", "(a commit)")} · by #{s(doc, "author")}"
        io.puts s(doc, "url")
        doc["revision"]?.try { |revision| revision(revision, io) unless revision.raw.nil? }
        doc["policy"]?.try do |policy|
          needs = list(policy, "needs").map(&.as_s)
          io.puts "Policy: #{s(policy, "state")}#{needs.empty? ? "" : "; #{needs.join("; ")}"}"
        end
        doc["landing"]?.try { |landing| io.puts "Landing: #{[s(landing, "state"), s(landing, "detail")].reject(&.empty?).join(" - ")}" }
        present(doc, "proof").try do |proof|
          io.puts "Proof: #{[s(proof, "kind"), s(proof, "state"), s(proof, "reason")].reject(&.empty?).join(" - ")}"
        end
        present(doc, "intent").try do |intent|
          list(intent, "findings").each { |finding| io.puts "Beyond what the review says: #{s(finding, "path")}: #{s(finding, "sentence")}" }
        end
        present(doc, "model_check").try do |check|
          io.puts "Model check (#{[s(check, "model"), s(check, "state")].reject(&.empty?).join(", ")}): #{s(check, "summary", s(check, "reason"))}"
          list(check, "findings").each do |finding|
            where = s(finding, "path")
            io.puts "  #{s(finding, "severity")}: #{where.empty? ? "" : "#{where}: "}#{s(finding, "sentence")}"
          end
        end
        list(doc, "agent_reviews").each do |verdict|
          io.puts "#{s(verdict, "agent")}: #{s(verdict, "verdict")} on v#{verdict["revision"]?} - #{s(verdict, "summary")}"
        end
        threads = list(doc, "threads")
        io.puts "\nThreads" unless threads.empty?
        threads.each { |thread| thread(thread, io) }
      end

      private def self.revision(revision, io) : Nil
        io << "Revision " << revision["number"]? << ": " << s(revision, "state")
        risk = s(revision, "risk")
        io << ", " << risk << " risk" unless risk.empty?
        io << ", " << revision["files"]? << " files +" << revision["additions"]? << " -" << revision["deletions"]?
        sha = s(revision, "head_sha")
        io << " (" << sha[0, 7] << ")" unless sha.empty?
        io << '\n'
        error = s(revision, "error")
        io.puts "  #{error}" unless error.empty?
      end

      private def self.thread(thread, io) : Nil
        io << "  #" << thread["id"]? << ' ' << s(thread, "state")
        io << " (outdated)" if thread["outdated"]?.try(&.as_bool?)
        path = s(thread, "path")
        io << ' ' << path unless path.empty?
        thread["line"]?.try(&.as_i?).try { |line| io << ':' << line }
        thread["task"]?.try(&.as_i64?).try { |task| io << " · task " << task << ' ' << s(thread, "task_state") }
        io << '\n'
        list(thread, "comments").each do |comment|
          body = comment["deleted"]?.try(&.as_bool?) ? "(deleted)" : s(comment, "body")
          io.puts "    #{s(comment, "author")}: #{body.gsub('\n', "\n      ")}"
        end
      end

      private def self.diff(doc, io, err) : Nil
        io.puts "#{s(doc, "review")} revision #{doc["revision"]?} (head #{s(doc, "head_sha")})"
        list(doc, "files").each do |file|
          tags = list(file, "tags").map(&.as_s)
          notes = [s(file, "change"), s(file, "risk"), "+#{file["additions"]?} -#{file["deletions"]?}"].reject(&.empty?)
          io.puts "\n== #{s(file, "path")} (#{notes.join(", ")})#{tags.empty? ? "" : " [#{tags.join(", ")}]"}"
          io.puts "   binary" if file["binary"]?.try(&.as_bool?)
          io.puts "   too large to show" if file["too_large"]?.try(&.as_bool?)
          list(file, "hunks").each do |hunk|
            io.puts "@@ -#{hunk["old_start"]?} +#{hunk["new_start"]?} @@ #{s(hunk, "section")}".rstrip
            list(hunk, "lines").each { |line| io << s(line, "kind") << s(line, "text") << '\n' }
          end
        end
        left = list(doc, "left_out").map(&.as_s)
        err.puts "Left io to keep the answer small: #{left.join(", ")}. Ask for one with --path." unless left.empty?
        hidden = doc["hidden"]?.try(&.as_i?) || 0
        err.puts "#{hidden} files are hidden from this agent." if hidden > 0
      end

      private def self.conflicts(doc, io, err) : Nil
        base = s(doc, "base")
        return io.puts "#{s(doc, "review")} merges into #{base}." if doc["merges"]?.try(&.as_bool?)
        io.puts "#{s(doc, "review")} does not merge into #{base} (head #{s(doc, "head_sha")}, #{base} #{s(doc, "target_sha")})"
        list(doc, "files").each do |file|
          io.puts "\n== #{s(file, "path")}"
          problem = s(file, "problem")
          io.puts "   #{problem}" unless problem.empty?
          list(file, "conflicts").each { |conflict| conflict(conflict, base, io) }
        end
        left = list(doc, "left_out").map(&.as_s)
        err.puts "Left out to keep the answer small: #{left.join(", ")}." unless left.empty?
        hidden = doc["hidden"]?.try(&.as_i?) || 0
        err.puts "#{hidden} files are hidden from this agent." if hidden > 0
      end

      private def self.conflict(conflict, base : String, io) : Nil
        {"before" => "before", "target" => "on #{base}", "change" => "this change"}.each do |field, name|
          line = conflict["#{field}_line"]?.try(&.as_i?)
          io.puts "-- #{name}#{line ? " (line #{line})" : ""}"
          text = s(conflict, field)
          text.empty? ? io.puts("   (no lines)") : text.each_line { |row| io.puts "   #{row}" }
        end
        list(conflict, "sources").each do |source|
          io.puts "   from #{s(source, "commit")[0, 7]} #{s(source, "review")} #{s(source, "title")} (#{s(source, "author")})".squeeze(' ')
        end
        hint = s(conflict, "hint")
        io.puts "   #{hint}" unless hint.empty?
      end

      private def self.work(doc, io) : Nil
        io.puts s(doc, "message")
        if batch = present(doc, "batch")
          io.puts "Batch #{batch["id"]?} on #{s(batch, "review")} (#{s(batch, "repository")}, #{s(batch, "branch", "no branch")}) from #{s(batch, "asked_by")}"
          summary = s(batch, "summary")
          io.puts "  #{summary}" unless summary.empty?
          list(batch, "files").each do |file|
            io.puts "  #{s(file, "path")}"
            list(file, "comments").each do |comment|
              io.puts "    task #{comment["task"]?} line #{comment["line"]?} (#{s(comment, "side")}): #{s(comment, "body")}"
            end
          end
          list(batch, "general").each { |note| io.puts "  task #{note["task"]?}: #{s(note, "body")}" }
        elsif task = present(doc, "task")
          io.puts "Task #{task["id"]?} (#{s(task, "kind")}) on #{s(task, "review")} #{s(task, "title")}"
          io.puts "  #{s(task, "repository")} · #{s(task, "branch", "no branch")} · #{s(task, "head_sha")}"
          path = s(task, "path")
          io.puts "  #{path}:#{task["line"]?}" unless path.empty?
          io.puts "  #{s(task, "instruction")}"
          io.puts "  attempt #{task["attempt"]?} of #{task["attempts_allowed"]?}"
        end
      end

      # Like grep: `repository:path:line:text` for a matching line, `-` instead of `:` for a line beside one.
      private def self.search(doc, io, err) : Nil
        list(doc, "repositories").each do |repository|
          name = s(repository, "repository")
          problem = s(repository, "problem")
          err.puts "#{name}: #{problem}" unless problem.empty?
          list(repository, "files").each do |file|
            list(file, "lines").each do |line|
              mark = line["match"]?.try(&.as_bool?) ? ':' : '-'
              io << name << ':' << s(file, "path") << mark << line["line"]? << mark << s(line, "text") << '\n'
            end
          end
          err.puts "#{name}: more lines match than are listed. Narrow the search." if repository["cut"]?.try(&.as_bool?)
        end
        skipped = list(doc, "not_searched").map(&.as_s)
        err.puts "Not searched: #{skipped.join(", ")}. Name one with --repo." unless skipped.empty?
        err.puts "#{doc["matches"]?} matching lines"
      end

      private def self.s(doc : JSON::Any, key : String, otherwise : String = "") : String
        doc[key]?.try(&.as_s?) || otherwise
      end

      private def self.list(doc : JSON::Any, key : String) : Array(JSON::Any)
        doc[key]?.try(&.as_a?) || [] of JSON::Any
      end

      private def self.present(doc : JSON::Any, key : String) : JSON::Any?
        value = doc[key]?
        value unless value.nil? || value.raw.nil?
      end
    end
  end
end
