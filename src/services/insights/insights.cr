module Vintage
  # The Insights page: how CI does, how long changes take, why landings stop and which teams are waited on. Read-only,
  # from rows Vintage keeps anyway. `Insights.for` loads them; `Report.build` only computes, so specs can give it rows.
  module Insights
    DAYS  = [7, 30, 90]
    LIMIT = 2000

    record Window, days : Int32, from : Time, to : Time do
      def self.last(days : Int32, now : Time = Azu::Clock.now) : Window
        new(days, now - days.days, now)
      end

      def includes?(time : Time?) : Bool
        !time.nil? && time >= from && time <= to
      end
    end

    # How many durations, their median and 90th percentile (nearest rank). Both nil when there are none.
    record Times, count : Int32, median : Time::Span?, p90 : Time::Span? do
      def self.of(spans : Array(Time::Span)) : Times
        sorted = spans.map { |span| span < Time::Span.zero ? Time::Span.zero : span }.sort
        return new(0, nil, nil) if sorted.empty?
        new(sorted.size, rank(sorted, 0.5), rank(sorted, 0.9))
      end

      private def self.rank(sorted : Array(Time::Span), share : Float64) : Time::Span
        sorted[{(share * sorted.size).ceil.to_i - 1, 0}.max]
      end
    end

    record Flow, repository : Repository, opened : Int32, landed : Int32, approved : Times, asked : Times,
      landing : Times, capped : Bool

    record Reason, kind : String, count : Int32, latest : Review?

    # `proved` counts the landings whose revision was proved; `trusted` those of them that landed with no person's
    # approval because the policy trusted their agent.
    record Landings, landed : Int32, stopped : Int32, cancelled : Int32, reasons : Array(Reason), proved : Int32 = 0,
      trusted : Int32 = 0 do
      # The share of finished landings that did not land, 0 to 100; nil when nothing finished.
      def stopped_share : Int32?
        total = landed + stopped
        total.zero? ? nil : (stopped * 100.0 / total).round.to_i
      end

      # The share of landings whose revision was proved, 0 to 100; nil when nothing landed.
      def proved_share : Int32?
        landed.zero? ? nil : (proved * 100.0 / landed).round.to_i
      end
    end

    record Longest, review : Review, waited : Time::Span

    # One team, or anyone with write access when `team` is nil.
    record Wait, team : String?, reviews : Int32, times : Times, waiting : Int32, longest : Longest? do
      def weight : Time::Span
        {times.median || Time::Span.zero, longest.try(&.waited) || Time::Span.zero}.max
      end
    end

    record Report, window : Window, flows : Array(Flow), landings : Landings, waits : Array(Wait), ci : CI::Summary

    # The rows a report is computed from. `open_reviews` are those open now, whenever they were opened.
    record Data, repositories : Array(Repository), reviews : Array(Review), open_reviews : Array(Review),
      linked : Array(Review), revisions : Array(Revision), approvals : Array(Approval), entries : Array(LandingEntry),
      teams : Policy::Teams, supervisors : Hash(Int64, Int64), capped : Set(Int64), proved : Set(Int64) = Set(Int64).new,
      attempts : Array(CI::Attempt) = [] of CI::Attempt

    def self.for(organization : Organization, repositories : Array(Repository), window : Window) : Report
      Report.build(load(organization, repositories, window), window)
    end

    def self.load(organization : Organization, repositories : Array(Repository), window : Window) : Data
      ids = repositories.map(&.id.not_nil!)
      reviews = [] of Review
      capped = Set(Int64).new
      ids.each do |id|
        found = Review.where(repository_id: id).where { created_at >= window.from }.where { created_at <= window.to }
          .order(created_at: :desc).limit(LIMIT + 1).all
        capped << id if found.size > LIMIT
        reviews.concat(found.first(LIMIT))
      end
      open_reviews = ids.empty? ? [] of Review : Review.where(repository_id: ids, status: Review::OPEN).order(created_at: :desc).limit(LIMIT).all
      all = (reviews + open_reviews).uniq(&.id)
      review_ids = all.map(&.id.not_nil!)
      revisions = review_ids.empty? ? [] of Revision : Revision.where(review_id: review_ids).all
      revision_ids = revisions.map(&.id.not_nil!)
      approvals = revision_ids.empty? ? [] of Approval : Approval.where(revision_id: revision_ids).order(created_at: :asc).all
      entries = ids.empty? ? [] of LandingEntry : LandingEntry.where(repository_id: ids)
        .where { created_at >= window.from }.order(created_at: :asc).all
      # A landing of a review opened before the window still counts on the Landings section; its review is loaded
      # for the link.
      missing = entries.map(&.review_id).uniq - review_ids
      linked = missing.empty? ? [] of Review : Review.where(id: missing).all
      landed = entries.select { |entry| entry.state == LandingEntry::LANDED }.map(&.revision_id)
      proved = landed.empty? ? Set(Int64).new : Proof.where(revision_id: landed, state: Proof::PROVED).all.map(&.revision_id).to_set
      Data.new(repositories, reviews, open_reviews, linked, revisions, approvals, entries,
        Policy::Teams.for(organization), Agents::Registry.supervisors(all + linked), capped, proved, CI.load(repositories, window))
    end

    struct Report
      def self.build(data : Data, window : Window, now : Time = Azu::Clock.now) : Report
        Builder.new(data, window, now).report
      end
    end

    # Computes a report from loaded rows.
    class Builder
      @revisions : Hash(Int64, Array(Revision))
      @approvals : Hash(Int64, Array(Approval))
      @reviews : Hash(Int64, Review)

      def initialize(@data : Data, @window : Window, @now : Time)
        @revisions = data.revisions.select(&.ready?).sort_by(&.number).group_by(&.review_id)
        @approvals = data.approvals.sort_by { |approval| approval.created_at || Time.unix(0) }.group_by(&.revision_id)
        @reviews = (data.reviews + data.open_reviews + data.linked).to_h { |review| {review.id.not_nil!, review} }
      end

      def report : Report
        Report.new(@window, flows, landings, waits, CI::Builder.new(@data.repositories, @data.attempts, @window).summary)
      end

      private def flows : Array(Flow)
        by_repository = @data.reviews.select { |review| @window.includes?(review.created_at) }.group_by(&.repository_id)
        landed = @data.entries.select { |entry| entry.state == LandingEntry::LANDED }.to_h { |entry| {entry.review_id, entry} }
        @data.repositories.map do |repository|
          id = repository.id.not_nil!
          reviews = by_repository[id]? || [] of Review
          approved = [] of Time::Span
          asked = [] of Time::Span
          landing = [] of Time::Span
          count = 0
          reviews.each do |review|
            entry = landed[review.id.not_nil!]?
            count += 1 if entry
            revision = entry.try { |found| revisions(review).find { |each| each.id == found.revision_id } } || revisions(review).last?
            next unless revision && (at = approved_at(review, revision))
            review.created_at.try { |opened| approved << at - opened }
            review.land_requested_at.try { |requested| asked << requested - at }
            if entry && (started = entry.created_at) && (finished = entry.finished_at)
              landing << finished - started
            end
          end
          Flow.new(repository, reviews.size, count, Times.of(approved), Times.of(asked), Times.of(landing),
            @data.capped.includes?(id))
        end
      end

      private def landings : Landings
        finished = @data.entries.select { |entry| @window.includes?(entry.finished_at || entry.updated_at) }
        stopped = finished.select { |entry| entry.state.in?(LandingEntry::FAILED, LandingEntry::CONFLICT) }
        reasons = stopped.group_by { |entry| Landing::Failure.kind(entry.state, entry.failure) }.map do |kind, entries|
          latest = entries.max_by { |entry| entry.finished_at || entry.created_at || Time.unix(0) }
          Reason.new(kind, entries.size, @reviews[latest.review_id]?)
        end
        reasons.sort_by! { |reason| {-reason.count, Landing::Failure::ALL.index(reason.kind) || 99} }
        landed = finished.select { |entry| entry.state == LandingEntry::LANDED }
        Landings.new(landed.size, stopped.size, finished.count { |entry| entry.state == LandingEntry::CANCELLED }, reasons,
          landed.count { |entry| @data.proved.includes?(entry.revision_id) }, trusted(landed))
      end

      # Proved landings that no person approved although the policy asked for approvals: trust let them through.
      private def trusted(landed : Array(LandingEntry)) : Int32
        approved = @data.approvals.map(&.revision_id).to_set
        revisions = @data.revisions.index_by(&.id.not_nil!)
        landed.count do |entry|
          next false unless @data.proved.includes?(entry.revision_id) && !approved.includes?(entry.revision_id)
          asked = revisions[entry.revision_id]?.try { |revision| Policy::Requirements.read(revision.requirements) }
          !asked.nil? && !asked.trust.nil? && !asked.needs.empty?
        end
      end

      private def waits : Array(Wait)
        met = Hash(String?, Array(Time::Span)).new { |hash, key| hash[key] = [] of Time::Span }
        reviewed = Hash(String?, Set(Int64)).new { |hash, key| hash[key] = Set(Int64).new }
        waiting = Hash(String?, Array(Longest)).new { |hash, key| hash[key] = [] of Longest }
        @reviews.each_value do |review|
          list = revisions(review)
          list.each do |revision|
            next unless (requirements = Policy::Requirements.read(revision.requirements)) && (arrived = revision.created_at)
            latest = revision == list.last
            requirements.needs.each_with_index do |need, index|
              if at = met_at(review, revision, requirements, index)
                next unless @window.includes?(arrived)
                met[need.team] << at - arrived
                reviewed[need.team] << review.id.not_nil!
              elsif latest && review.status == Review::OPEN
                waiting[need.team] << Longest.new(review, @now - arrived)
                reviewed[need.team] << review.id.not_nil!
              end
            end
          end
        end
        teams = (met.keys + waiting.keys).uniq
        list = teams.map do |team|
          now = waiting[team]? || [] of Longest
          Wait.new(team, reviewed[team].size, Times.of(met[team]? || [] of Time::Span), now.size, now.max_by?(&.waited))
        end
        # The bottleneck first: the longer of the usual wait and the wait still going on now.
        list.sort_by { |wait| {-wait.weight.total_seconds, -wait.waiting, wait.team || ""} }
      end

      private def revisions(review : Review) : Array(Revision)
        @revisions[review.id.not_nil!]? || [] of Revision
      end

      # When the approvals the policy asks for were first all given on `revision`: its arrival when nobody had to
      # approve, else the approval that completed them. Nil when they are not all given yet. A proof is not an
      # approval, so it is not waited for here.
      private def approved_at(review : Review, revision : Revision) : Time?
        requirements = Policy::Requirements.read(revision.requirements)
        return nil unless requirements
        return revision.created_at if requirements.needs.empty?
        replay(review, revision, requirements) { |status| status.lines.all?(&.met?) }
      end

      private def met_at(review : Review, revision : Revision, requirements : Policy::Requirements, index : Int32) : Time?
        replay(review, revision, requirements) { |status| status.lines[index].met? }
      end

      private def replay(review : Review, revision : Revision, requirements : Policy::Requirements, & : Policy::Status -> Bool) : Time?
        approvals = @approvals[revision.id.not_nil!]? || [] of Approval
        excluded = @data.supervisors[review.id.not_nil!]?.try { |id| Set{id} } || Set(Int64).new
        approvals.each_index do |index|
          status = Policy::Status.for(requirements, approvals[0..index], @data.teams, excluded)
          next unless yield status
          given = approvals[index].created_at
          arrived = revision.created_at
          # An approval cannot come before its revision; clocks that disagree are read as "at once".
          return given && arrived && given < arrived ? arrived : given
        end
        nil
      end
    end
  end
end
