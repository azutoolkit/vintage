require "option_parser"
require "json"
require "uri"
require "./client"
require "./workdir"
require "./render"

module Vintage
  # The `vintage` command. Each command is one route of a Vintage server's /api/v1, called with an agent's token.
  module Cli
    # The call was wrong: nothing was sent. Exit code 2.
    class Usage < Exception
    end

    # It ran and did not work. Exit code 1.
    class Failed < Exception
    end

    # name => {arguments, what it does}
    COMMANDS = {
      "repos"          => {"", "list the repositories this agent was given"},
      "submit"         => {"", "open a review for a pushed branch, or add a revision to one"},
      "review"         => {"NUMBER", "a review's state, policy, landing and threads"},
      "diff"           => {"NUMBER", "the diff of a review's latest read revision"},
      "conflicts"      => {"NUMBER", "what keeps a review from merging, both sides of each conflict"},
      "land"           => {"NUMBER", "ask for a review to be landed"},
      "work"           => {"", "wait for the next task"},
      "progress"       => {"TASK MESSAGE", "say what you are doing on a task"},
      "reply"          => {"THREAD BODY", "reply in a thread"},
      "comment"        => {"NUMBER BODY", "open a thread on a review"},
      "delete-comment" => {"COMMENT", "delete a comment this agent wrote"},
      "verdict"        => {"NUMBER VERDICT", "give a verdict on someone else's review: approve, changes or comment"},
      "search"         => {"QUERY", "find text in the code"},
    }

    def self.run(args : Array(String), env : Hash(String, String), stdout : IO, stderr : IO, stdin : IO = STDIN,
                 transport : Transport? = nil, dir : String = Dir.current) : Int32
      Runner.new(env, stdout, stderr, stdin, transport, dir).run(args.dup)
    end

    def self.usage : String
      String.build do |text|
        text << "Usage: vintage <command> [arguments] [options]\n\n"
        COMMANDS.each { |name, (arguments, does)| text << "  " << "#{name} #{arguments}".ljust(24) << does << '\n' }
        text << "  " << "version".ljust(24) << "print the version\n"
        text << "  " << "help [command]".ljust(24) << "this text, or a command's options\n\n"
        text << "Every command takes --json (the server's answer, unchanged), --url and --help.\n"
        text << "VINTAGE_URL is the server's address and VINTAGE_TOKEN an agent's token.\n"
        text << "Exit codes: 0 done, 1 refused or failed, 2 the call was wrong and nothing was sent.\n"
      end
    end

    private record Request, method : String, path : String, body : String? = nil, patience : Time::Span = 30.seconds

    private class Runner
      @values = {} of String => String
      @lists = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
      @switches = Set(String).new

      def initialize(@env : Hash(String, String), @out : IO, @err : IO, @in : IO, @transport : Transport?, @dir : String)
      end

      def run(args : Array(String)) : Int32
        name = args.shift?
        case name
        when nil, "help", "--help", "-h"
          topic = args.first?
          return run([topic, "--help"]) if name == "help" && topic && COMMANDS.has_key?(topic)
          @out.print Cli.usage
          return name.nil? ? 2 : 0
        when "version", "--version"
          @out.puts Vintage::VERSION
          return 0
        end
        raise Usage.new("unknown command #{name.inspect}\n\n#{Cli.usage}") unless COMMANDS.has_key?(name)

        parser = parser(name)
        positional = [] of String
        parser.unknown_args { |before, after| positional = before + after }
        parser.parse(args)
        if @switches.includes?("help")
          @out.puts parser
          return 0
        end
        request = request(name, positional)
        transport = connect
        push if name == "submit" && @switches.includes?("push")
        answer(name, call(transport, request))
      rescue ex : Usage | OptionParser::Exception
        @err.puts "vintage: #{ex.message}"
        2
      rescue ex : Failed
        @err.puts "vintage: #{ex.message}"
        1
      end

      private def parser(name : String) : OptionParser
        arguments, does = COMMANDS[name]
        OptionParser.new do |parser|
          parser.banner = "Usage: #{["vintage", name, arguments, "[options]"].reject(&.empty?).join(" ")}\n#{does.capitalize}.\n"
          case name
          when "submit"
            value parser, "--title TEXT", "One line. Required for a new review"
            value parser, "--intent TEXT", "What the change does (@file reads a file, - reads stdin)"
            value parser, "--why TEXT", "Why it is needed (@file or - as well)"
            value parser, "--repo OWNER/NAME", "The repository. Default: this directory's origin"
            value parser, "--head BRANCH", "The pushed branch or a full commit id. Default: the current branch"
            value parser, "--base BRANCH", "The branch the change is for. Default: the default branch"
            value parser, "--review NUMBER", "Add a revision to this review instead of opening one"
            many parser, "--claim TEXT", "A statement a reviewer can check; end it with @path:line to point at code. Repeat"
            many parser, "--answers TASK", "A task id this revision answers. Repeat. Needs --review"
            value parser, "--batch ID", "The batch this revision answers. Needs --review"
            value parser, "--proof KIND", "fix or refactor"
            many parser, "--test PATH", "A test file the fix adds or changes. Repeat. Needs --proof fix"
            switch parser, "--no-proof", "Remove the review's proof declaration"
            switch parser, "--push", "Run git push origin <branch> first"
          when "diff"
            value parser, "--path PATH", "Only this file"
          when "work"
            value parser, "--wait SECONDS", "How long to wait when there is none: 0 to 50. Default 20"
          when "progress"
            switch parser, "--failed", "Give the task back as not done; the message is the reason"
          when "reply"
            switch parser, "--done", "Finish the thread's task with this reply"
          when "comment"
            value parser, "--path PATH", "The file the comment is on"
            value parser, "--line NUMBER", "The line"
            value parser, "--side SIDE", "new (default) or old"
          when "verdict"
            value parser, "--summary TEXT", "What you found (@file or - as well)"
            value parser, "--head SHA", "The head_sha of the diff you read (vintage diff shows it). Required"
            value parser, "--task ID", "The review task this verdict finishes"
          when "search"
            value parser, "--repo OWNER/NAME", "Only this repository"
            value parser, "--path GLOB", "Only matching paths: src/**/*.rb"
            value parser, "--review NUMBER", "Search this review's code as the change leaves it"
            switch parser, "--regex", "Read the query as an extended regular expression"
            switch parser, "--case", "Match case exactly"
            switch parser, "--word", "Whole words only"
          end
          switch parser, "--json", "Print the server's answer unchanged"
          value parser, "--url URL", "The server. Default: VINTAGE_URL"
          switch parser, "--insecure-http", "Allow plain http:// to another machine"
          switch parser, "--help", "Show this"
          parser.on("-h", "Show this") { @switches << "help" }
          parser.invalid_option { |flag| raise Usage.new("vintage #{name} has no option #{flag}. See vintage #{name} --help.") }
          parser.missing_option { |flag| raise Usage.new("#{flag} needs a value.") }
        end
      end

      private def value(parser, flag : String, help : String) : Nil
        parser.on(flag, help) { |given| @values[key(flag)] = given }
      end

      private def many(parser, flag : String, help : String) : Nil
        parser.on(flag, help) { |given| @lists[key(flag)] << given }
      end

      private def switch(parser, flag : String, help : String) : Nil
        parser.on(flag, help) { @switches << key(flag) }
      end

      private def key(flag : String) : String
        flag.split(' ').first.lchop("--")
      end

      private def request(name : String, positional : Array(String)) : Request
        expected = COMMANDS[name][0].split(' ', remove_empty: true)
        unless positional.size == expected.size
          raise Usage.new("vintage #{name} takes #{expected.empty? ? "no arguments" : expected.join(" ")}. See vintage #{name} --help.")
        end
        case name
        when "repos"     then Request.new("GET", "/repositories")
        when "submit"    then Request.new("POST", "/changesets", submission, 60.seconds)
        when "review"    then Request.new("GET", "/reviews/#{number(positional[0])}")
        when "conflicts" then Request.new("GET", "/reviews/#{number(positional[0])}/conflicts")
        when "diff"      then Request.new("GET", "/reviews/#{number(positional[0])}/diff#{query({"path" => @values["path"]?})}")
        when "land"      then Request.new("POST", "/reviews/#{number(positional[0])}/land")
        when "work"      then work
        when "progress"  then Request.new("POST", "/tasks/#{number(positional[0])}/progress", {message: text(positional[1]), failed: @switches.includes?("failed")}.to_json)
        when "reply"     then Request.new("POST", "/threads/#{number(positional[0])}/replies", {body: text(positional[1]), finish_task: @switches.includes?("done")}.to_json)
        when "comment"   then comment(positional)
        when "verdict"   then verdict(positional)
        when "search"    then search(positional[0])
        else                  Request.new("POST", "/comments/#{number(positional[0])}/delete")
        end
      end

      private def work : Request
        wait = @values["wait"]?.try { |given| number(given).to_i } || 20
        raise Usage.new("--wait is 0 to 50 seconds.") unless 0 <= wait <= 50
        Request.new("POST", "/work", {wait: wait}.to_json, (wait + 20).seconds)
      end

      private def comment(positional : Array(String)) : Request
        body = {"body" => JSON::Any.new(text(positional[1]))}
        @values["path"]?.try { |path| body["path"] = JSON::Any.new(path) }
        @values["line"]?.try { |line| body["line"] = JSON::Any.new(number(line)) }
        @values["side"]?.try { |side| body["side"] = JSON::Any.new(side) }
        raise Usage.new("--line needs --path.") if body.has_key?("line") && !body.has_key?("path")
        Request.new("POST", "/reviews/#{number(positional[0])}/threads", body.to_json)
      end

      private def verdict(positional : Array(String)) : Request
        summary = @values["summary"]? || raise Usage.new("vintage verdict needs --summary.")
        body = {"verdict" => JSON::Any.new(positional[1]), "summary" => JSON::Any.new(text(summary, files: true))}
        head = @values["head"]? || raise Usage.new("vintage verdict needs --head: the head_sha of the diff you read (vintage diff NUMBER shows it).")
        body["head"] = JSON::Any.new(head)
        @values["task"]?.try { |task| body["task"] = JSON::Any.new(number(task)) }
        Request.new("POST", "/reviews/#{number(positional[0])}/verdict", body.to_json)
      end

      private def search(text : String) : Request
        fields = {"query" => text, "repository" => @values["repo"]?, "path" => @values["path"]?,
                  "review" => @values["review"]?.try { |given| number(given).to_s }} of String => String?
        {"regex" => "regex", "case" => "match_case", "word" => "word"}.each do |flag, field|
          fields[field] = "true" if @switches.includes?(flag)
        end
        Request.new("GET", "/search#{query(fields)}")
      end

      # Only what was given is sent: for a revision, what is left out stays as the review has it.
      private def submission : String
        body = {} of String => JSON::Any
        review = @values["review"]?.try { |given| number(given) }
        body["review"] = JSON::Any.new(review) if review
        repository = @values["repo"]? || (Workdir.repository(@dir) unless review)
        head = @values["head"]? || (Workdir.branch(@dir) if review.nil? || @switches.includes?("push"))
        unless review
          raise Usage.new("Which repository? This directory has no origin: pass --repo OWNER/NAME.") unless repository
          raise Usage.new("Which branch? This directory is not on one: pass --head BRANCH.") unless head
          raise Usage.new("A new review needs --title.") unless @values.has_key?("title")
        end
        body["repository"] = JSON::Any.new(repository) if repository
        if head
          body["head"] = JSON::Any.new(head)
          @values["head"] = head
        end
        {"title", "base"}.each { |name| @values[name]?.try { |given| body[name] = JSON::Any.new(given) } }
        {"intent", "why"}.each { |name| @values[name]?.try { |given| body[name] = JSON::Any.new(text(given, files: true)) } }
        body["claims"] = JSON::Any.new(@lists["claim"].map { |claim| claim(claim) }) if @lists.has_key?("claim")
        body["answers"] = JSON::Any.new(@lists["answers"].map { |task| JSON::Any.new(number(task)) }) if @lists.has_key?("answers")
        @values["batch"]?.try { |batch| body["batch"] = JSON::Any.new(number(batch)) }
        proof(body)
        body.to_json
      end

      private def proof(body : Hash(String, JSON::Any)) : Nil
        if @switches.includes?("no-proof")
          raise Usage.new("--no-proof and --proof cannot go together.") if @values.has_key?("proof")
          body["proof"] = JSON::Any.new(nil)
        elsif kind = @values["proof"]?
          tests = (@lists["test"]? || [] of String).map { |path| JSON::Any.new(path) }
          body["proof"] = JSON::Any.new({"kind" => JSON::Any.new(kind), "tests" => JSON::Any.new(tests)})
        elsif @lists.has_key?("test")
          raise Usage.new("--test needs --proof fix.")
        end
      end

      # "text@path:line" points the claim at code; without that ending it is the text alone.
      private def claim(given : String) : JSON::Any
        claim = {} of String => JSON::Any
        if match = given.match(/\A(.+)@([^\s@:]+)(?::(\d+))?\z/m)
          claim["text"] = JSON::Any.new(match[1].rstrip)
          claim["path"] = JSON::Any.new(match[2])
          match[3]?.try { |line| claim["line"] = JSON::Any.new(line.to_i64) }
        else
          claim["text"] = JSON::Any.new(given)
        end
        JSON::Any.new(claim)
      end

      private def push : Nil
        branch = @values["head"]? || raise Usage.new("--push needs a branch: pass --head BRANCH.")
        raise Usage.new("--push needs a branch name, not a commit id.") if branch.matches?(/\A[0-9a-f]{40}\z/)
        raise Failed.new("git push origin #{branch} failed; nothing was submitted.") unless Workdir.push(@dir, branch, @err)
      end

      private def connect : Transport
        address = @values["url"]? || @env["VINTAGE_URL"]?.presence || raise Usage.new("Set VINTAGE_URL to the server's address (https://vintage.example.com), or pass --url.")
        Address.problem(address, @switches.includes?("insecure-http")).try { |problem| raise Usage.new(problem) }
        token = @env["VINTAGE_TOKEN"]?.presence || raise Usage.new("Set VINTAGE_TOKEN to an agent's token. An organization owner makes one under Settings, Agents.")
        @transport || Http.new(URI.parse(address), token)
      end

      private def call(transport : Transport, request : Request) : Answer
        transport.call(request.method, request.path, request.body, request.patience)
      rescue ex : IO::Error | Socket::Error | OpenSSL::Error
        raise Failed.new("could not reach the server: #{ex.message}")
      end

      private def answer(name : String, answer : Answer) : Int32
        json = @switches.includes?("json")
        doc = JSON.parse(answer.body) rescue nil
        if 200 <= answer.status < 300
          raise Failed.new("the server answered something that is not JSON. Is the address a Vintage server?") unless doc
          json ? @out.puts(answer.body) : Render.show(name, doc, @out, @err)
          return 0
        end
        @out.puts answer.body if json && doc
        @err.puts "vintage: #{refusal(answer, doc)}"
        1
      end

      private def refusal(answer : Answer, doc : JSON::Any?) : String
        said = doc.try(&.["error"]?).try(&.["message"]?).try(&.as_s?)
        case answer.status
        when 401 then "the server did not accept the token in VINTAGE_TOKEN."
        when 429 then "#{said || "Too many calls."} Try again in #{answer.retry_after || "30"} seconds."
        else          said || "the server answered #{answer.status}."
        end
      end

      private def number(given : String) : Int64
        given.lchop("V-").lchop("v-").to_i64? || raise Usage.new("#{given.inspect} is not a number.")
      end

      # `-` reads stdin. With `files`, `@path` reads that file (option values only: a comment may begin with a mention).
      private def text(given : String, files : Bool = false) : String
        return @in.gets_to_end if given == "-"
        return given unless files && given.starts_with?('@')
        File.read(given.lchop('@'))
      rescue ex : File::Error
        raise Usage.new("#{given.lchop('@')} could not be read.")
      end

      private def query(fields : Hash(String, String?)) : String
        given = fields.compact
        given.empty? ? "" : "?#{URI::Params.encode(given)}"
      end
    end
  end
end
