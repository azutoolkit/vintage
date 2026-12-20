module Vintage
  module Repositories
    # Which files one viewer sees inside Vintage. The organization's policy may keep paths for some teams
    # (`visibility:`); this is the one place that says who sees what, and every page, tool and message asks it.
    #
    # A file is hidden from a viewer when an entry matches it and the viewer is in none of that entry's teams.
    # Owners of the organization see everything. An agent sees what the person who answers for it sees. Whoever
    # opened a review sees all of it (`on`): it is their own change.
    #
    # This hides paths in Vintage only. It does not stop a clone; GitHub decides who can fetch a repository.
    class Visibility
      NOTE = "hidden by the organization's rules"

      # One entry ready to match: the repositories it covers (none means all), its patterns and its teams.
      record Entry, repositories : Set(String), patterns : Array(Regex), teams : Array(String) do
        # Without a repository (a line about none in particular) every entry counts.
        def covers?(repository : Repository?, path : String) : Bool
          (repositories.empty? || repository.nil? || repositories.includes?(repository.name.downcase)) && patterns.any?(&.matches?(path))
        end
      end

      @user_id : Int64?
      @agent_id : Int64?

      # `entries` are the ones this viewer is in no team of: the only ones that hide anything from them.
      def initialize(@entries : Array(Entry) = [] of Entry, @user_id : Int64? = nil, @agent_id : Int64? = nil)
      end

      def self.everything : Visibility
        new
      end

      def self.for(organization : Organization, user : User) : Visibility
        declared = entries(organization)
        return everything if declared.empty?
        return everything if Organizations::Directory.membership(organization, user.github_id).try(&.admin?)
        new(closed(declared, organization, user.github_id), user_id: user.id)
      end

      def self.for(agent : Agent, organization : Organization? = nil) : Visibility
        organization ||= Organization.find!(agent.organization_id)
        declared = entries(organization)
        return everything if declared.empty?
        return everything if Organizations::Directory.membership(organization, agent.supervisor_github_id).try(&.admin?)
        new(closed(declared, organization, agent.supervisor_github_id), agent_id: agent.id)
      end

      # What someone in no team sees: for text that goes where Vintage cannot tell who reads it (a Slack channel).
      def self.nobody(organization : Organization) : Visibility
        new(entries(organization))
      end

      # The policy's entries. A stored policy that no longer parses (saving checks it, so only one from another
      # version can) hides every file from everyone but owners: what it meant to hide cannot be known.
      def self.entries(organization : Organization) : Array(Entry)
        text = organization.policy
        return [] of Entry if text.nil? || !text.includes?("visibility")
        Policy::Document.parse(text).visibility.map do |hidden|
          Entry.new(hidden.repositories.map(&.downcase).to_set, hidden.paths.map { |path| Policy::Glob.regex(path) }, hidden.teams)
        end
      rescue Policy::Invalid
        [Entry.new(Set(String).new, [/\A/], [] of String)]
      end

      private def self.closed(declared : Array(Entry), organization : Organization, github_id : Int64?) : Array(Entry)
        return declared unless github_id
        teams = Policy::Teams.for(organization)
        declared.reject { |entry| entry.teams.any? { |team| teams.member?(team, github_id) } }
      end

      # True when nothing is hidden from this viewer.
      def everything? : Bool
        @entries.empty?
      end

      # The same viewer looking at `review`: all of it when they opened it.
      def on(review : Review) : Visibility
        own = (!@user_id.nil? && review.author_user_id == @user_id) || (!@agent_id.nil? && review.agent_id == @agent_id)
        own ? Visibility.everything : self
      end

      def visible?(repository : Repository?, path : String?) : Bool
        return true if path.nil? || @entries.empty?
        @entries.none?(&.covers?(repository, path))
      end

      # A changed file is seen only when both its names are: a rename out of a hidden directory shows where it was.
      def visible?(repository : Repository?, path : String?, old_path : String?) : Bool
        visible?(repository, path) && visible?(repository, old_path)
      end

      # Whether the viewer sees every file `revision` changes. Approving a revision takes that.
      def sees?(repository : Repository, revision : Revision) : Bool
        return true if @entries.empty?
        RevisionFile.where(revision_id: revision.id.not_nil!).all.all? { |file| visible?(repository, file.path, file.old_path) }
      end

      # "2 files are hidden by the organization's rules."
      def self.sentence(count : Int32) : String
        "#{count} #{count == 1 ? "file is" : "files are"} #{NOTE}."
      end

      PATH = %r{[\w.@~+-]*(?:/[\w.@~+-]+)+|[\w@~+-]+(?:\.[\w@~+-]+)+}

      # `text` with every hidden path in it taken out: for sentences Vintage wrote that name files (a conflict,
      # a failed proof).
      def scrub(repository : Repository?, text : String) : String
        return text if @entries.empty?
        text.gsub(PATH) do |token|
          path = token.rchop('.')
          visible?(repository, path.lchop('/')) ? token : "a hidden file#{token.ends_with?('.') ? "." : ""}"
        end
      end
    end
  end
end
