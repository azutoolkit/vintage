module Vintage
  module Notify
    # Who an event is for, as GitHub user ids: a member is told whether or not they ever signed in.
    module Recipients
      # The person a review belongs to: its author, or whoever answers for the agent that opened it.
      def self.owner(review : Review) : Int64?
        return supervisor(review.agent_id) if review.agent_id
        person(review.author_user_id) || member(review.organization_id, review.author_name)
      end

      def self.supervisor(agent_id : Int64?) : Int64?
        agent_id.try { |id| Agent.find?(id) }.try(&.supervisor_github_id)
      end

      def self.person(user_id : Int64?) : Int64?
        user_id.try { |id| User.find?(id) }.try(&.github_id)
      end

      # A member by the name Vintage recorded for them (`@login` or `login`).
      def self.member(organization_id : Int64, name : String?) : Int64?
        login = name.try(&.lchop('@').presence) || return nil
        Membership.find_by(organization_id: organization_id, login: login).try(&.github_user_id)
      end

      # The members of the teams whose approval is still missing. A requirement open to every member with
      # write access names nobody.
      def self.approvers(organization : Organization, status : Policy::Status) : Array(Int64)
        teams = Policy::Teams.for(organization)
        status.open.compact_map(&.need.team).flat_map { |slug| teams.members(slug).to_a }.uniq
      end

      # The review's owner and whoever asked for it to land.
      def self.landing(review : Review, entry : LandingEntry) : Array(Int64)
        [owner(review), member(review.organization_id, entry.requested_by)].compact
      end

      # Whoever asked for the landing that put `sha` on the default branch.
      def self.landed(repository : Repository, sha : String) : Array(Int64)
        entry = LandingEntry.where(repository_id: repository.id.not_nil!, landed_sha: sha, state: LandingEntry::LANDED).order(id: :desc).first?
        [entry.try { |landed| member(repository.organization_id, landed.requested_by) }].compact
      end

      # Whoever asked for the landing that put `sha` on the default branch, and the supervisor of the agent whose
      # change it was.
      def self.culprit(repository : Repository, sha : String) : Array(Int64)
        entry = LandingEntry.where(repository_id: repository.id.not_nil!, landed_sha: sha, state: LandingEntry::LANDED).order(id: :desc).first?
        return [] of Int64 unless entry
        agent = Review.find?(entry.review_id).try(&.agent_id)
        [member(repository.organization_id, entry.requested_by), agent.try { |id| supervisor(id) }].compact.uniq
      end

      # Those of `people` who are members and may read `repository`.
      def self.readers(repository : Repository, people : Array(Int64)) : Array(Int64)
        return people if people.empty?
        organization = Organization.find?(repository.organization_id) || return [] of Int64
        people.select do |github_user_id|
          membership = Organizations::Directory.membership(organization, github_user_id)
          !membership.nil? && Repositories::Access.new(organization, membership).read?(repository)
        end
      end
    end
  end
end
