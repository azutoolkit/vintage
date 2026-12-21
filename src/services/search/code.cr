module Vintage
  # Searching the code Vintage mirrors. Git answers (`Git::Mirror#grep`), so there is no index to keep.
  module Search
    # What is searched for. `path` is a glob that keeps the search to matching files.
    record Query, text : String, regex : Bool = false, match_case : Bool = false, word : Bool = false, path : String = "" do
      # The expression that finds the match inside a line, for marking it; nil when Crystal cannot read it.
      def marker : Regex?
        source = regex ? text : Regex.escape(text)
        source = "\\b(?:#{source})\\b" if word
        Regex.new(source, match_case ? Regex::Options::None : Regex::Options::IGNORE_CASE)
      rescue ArgumentError
        nil
      end
    end

    record Line, number : Int32, text : String, match : Bool
    record Found, path : String, lines : Array(Line)

    # One repository's answer. `cut` when there were more matching lines than are shown; `problem` when the
    # repository could not be searched.
    record Result, repository : Repository, sha : String, files : Array(Found), matches : Int32,
      cut : Bool = false, problem : String = ""

    # `left_out` names repositories past the limit; `refusal` says why nothing was searched.
    record Answer, results : Array(Result), left_out : Array(String) = [] of String, refusal : String = "" do
      def matches : Int32
        results.sum(&.matches)
      end
    end

    # Where to search: a repository at its default branch, or at `sha` (a review's head).
    record Target, repository : Repository, sha : String? = nil

    module Code
      MIN_QUERY        =   2
      MAX_QUERY        = 200
      MAX_REPOSITORIES =  20
      # Matching lines shown for one repository.
      MAX_MATCHES = 200
      MAX_LINE    = 400
      TIMEOUT     = 5.seconds
      # A mirror older than this is fetched before it is searched, for at most `MAX_FETCHES` repositories a search.
      STALE       = 10.minutes
      MAX_FETCHES = 3
      # Searches a minute for one person or agent.
      RATE = Azu::Handler::Throttle::Limits.new(60, 60, AuthThrottle.setting("SEARCH_RATE_LIMIT", 30))

      # Why `query` cannot be searched, nil when it can.
      def self.refusal(query : Query) : String?
        text = query.text
        return "Type at least #{MIN_QUERY} characters to search for." if text.size < MIN_QUERY
        return "Search for at most #{MAX_QUERY} characters." if text.size > MAX_QUERY
        return "Search for text on one line." if text.includes?('\n') || text.includes?('\0')
        return "That path filter cannot be used. Write a pattern such as src/**/*.rb." unless Git::Mirror.glob?(query.path)
        nil
      end

      # Seconds to wait when `who` has searched too often, nil otherwise.
      def self.wait(who : String) : Int32?
        Agents::RateLimit.store.hit("search:#{who}", RATE).retry_after
      end

      # `targets` are repositories the caller may read: this does not ask again. A file `visibility` hides is
      # left out and not counted, so a count never says a word is in a hidden file.
      def self.run(query : Query, targets : Array(Target), visibility : Repositories::Visibility) : Answer
        if refused = refusal(query)
          return Answer.new([] of Result, refusal: refused)
        end
        searched = targets.first(MAX_REPOSITORIES)
        results = [] of Result
        fetches = 0
        searched.each do |target|
          if target.sha.nil? && fetches < MAX_FETCHES && stale?(target.repository)
            fetches += 1
            refresh(target.repository)
          end
          result = one(query, target, visibility)
          return Answer.new([] of Result, refusal: result.problem) if result.problem == BAD_PATTERN
          results << result
        end
        Answer.new(results, targets.skip(MAX_REPOSITORIES).map(&.repository.full_name))
      end

      BAD_PATTERN = "That is not a valid regular expression."

      private def self.stale?(repository : Repository) : Bool
        fetched = repository.fetched_at
        return false if repository.fetch_error.presence # it failed last time: reading a revision tries again
        fetched.nil? || Azu::Clock.now - fetched > STALE || !Git::Mirror.for(repository).exists?
      end

      # Brings the mirror up to date with the host. A failure is logged: what the mirror holds is searched.
      private def self.refresh(repository : Repository) : Nil
        organization = Organization.find?(repository.organization_id) || return
        mirror = Git::Mirror.for(repository)
        mirror.ensure!
        mirror.fetch(Hosts.current.remote(organization, repository))
        now = Time.utc
        Repository.where(id: repository.id.not_nil!).update_all(fetched_at: now, fetch_error: nil, updated_at: now)
        repository.fetched_at = now
      rescue ex : Git::Error | IO::Error | Socket::Error
        Log.warn { "Search could not fetch #{repository.full_name}: #{ex.message}" }
        Repository.where(id: repository.id.not_nil!).update_all(fetch_error: "Could not be fetched.", updated_at: Time.utc)
      end

      private def self.one(query : Query, target : Target, visibility : Repositories::Visibility) : Result
        repository = target.repository
        none = [] of Found
        mirror = Git::Mirror.for(repository)
        sha = target.sha || (mirror.exists? ? mirror.branch(repository.default_branch) : nil)
        return Result.new(repository, "", none, 0, problem: "This repository has not been fetched yet.") unless sha
        rows = mirror.grep(sha, query.text, regex: query.regex, ignore_case: !query.match_case, word: query.word,
          glob: query.path, timeout: TIMEOUT)
        gather(repository, sha, rows, visibility)
      rescue Git::BadPattern
        Result.new(target.repository, "", [] of Found, 0, problem: BAD_PATTERN)
      rescue Git::TooLarge
        Result.new(target.repository, "", [] of Found, 0, problem: "Too many matches to show. Search for something longer, or add a path filter.")
      rescue ex : Git::Error
        Log.warn { "Search failed in #{target.repository.full_name}: #{ex.message}" }
        slow = ex.message.try(&.starts_with?("Git took longer"))
        Result.new(target.repository, "", [] of Found, 0, problem: slow ? "The search took too long here. Add a path filter." : "This repository could not be searched.")
      end

      private def self.gather(repository : Repository, sha : String, rows : Array(Git::Mirror::Grepped), visibility : Repositories::Visibility) : Result
        files = [] of Found
        matches = 0
        cut = false
        rows.chunk_while { |one, other| one.path == other.path }.each do |group|
          next unless visibility.visible?(repository, group.first.path)
          if matches >= MAX_MATCHES
            cut = true
            break
          end
          lines = [] of Line
          group.each do |row|
            if row.match
              if matches >= MAX_MATCHES
                cut = true
                break
              end
              matches += 1
            end
            lines << Line.new(row.line, row.text.size > MAX_LINE ? row.text[0, MAX_LINE] : row.text, row.match)
          end
          files << Found.new(group.first.path, lines)
        end
        Result.new(repository, sha, files, matches, cut)
      end
    end
  end
end
