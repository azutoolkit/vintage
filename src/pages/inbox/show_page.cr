module Vintage
  struct Inbox::ShowPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@shell : Shell::Data, @organization : Organization, @repositories : Int64,
                   @rows : Array(Reviews::Listing::Row), @filterable : Array(Repository), @filter : String?,
                   @standing : Hash(Int64, Policy::Status) = {} of Int64 => Policy::Status,
                   @batch : Array(String) = [] of String, @messages : Hash(String, String) = {} of String => String,
                   @view : String = Inbox::Views::EVERYTHING, @total : Int32 = 0,
                   @visibility : Repositories::Visibility = Repositories::Visibility.everything)
    end

    def render_html : String
      view data: Shell.with(@shell, {
        "repository_count" => @repositories,
        "suspended"        => @organization.state == Organization::SUSPENDED,
        "reviews"          => @rows.map { |row| row(row) },
        "groups"           => groups,
        "filterable"       => @filterable.map { |repository| {"name" => repository.name, "selected" => repository.name == @filter} },
        "filter"           => @filter || "",
        "messages"         => @messages,
        "batch"            => {"count" => @batch.size, "reviews" => @batch.join(",")},
        "summary"          => summary,
        "view"             => @view,
        "views"            => views,
      })
    end

    # "7 reviews across 3 repositories, riskiest first."
    private def summary : String
      count = @rows.size
      repositories = @rows.map(&.repository.id).uniq.size
      words = "#{count} review#{count == 1 ? "" : "s"}"
      words += " across #{repositories} repositor#{repositories == 1 ? "y" : "ies"}" if repositories > 1
      "#{words}, riskiest first."
    end

    # The view switch: links that keep the repository filter.
    private def views
      [Inbox::Views::NEEDS, Inbox::Views::MINE, Inbox::Views::EVERYTHING].map do |key|
        query = [] of String
        query << "show=#{key}" unless key.empty?
        @filter.try { |name| query << "repository=#{URI.encode_www_form(name)}" }
        href = "/#{@organization.slug}/inbox#{query.empty? ? "" : "?#{query.join("&")}"}"
        {"key" => key, "label" => Inbox::Views::LABELS[key], "href" => href, "current" => key == @view,
         "shortcut" => {Inbox::Views::NEEDS => "g n", Inbox::Views::MINE => "g m"}[key]? || ""}
      end
    end

    GROUPS = {"high" => "Security and high-risk logic", "medium" => "Quick intent check", "low" => "Mechanical",
              "" => "Not read yet", "approved" => "Approved"}

    # The rows under one heading per risk, riskiest first; what is already approved comes last.
    private def groups
      GROUPS.compact_map do |key, title|
        members = @rows.select { |row| group(row) == key }
        members.empty? ? nil : {"key" => key, "title" => title, "reviews" => members.map { |member| row(member) }}
      end
    end

    private def group(row : Reviews::Listing::Row) : String
      status(row).try(&.satisfied?) ? "approved" : (row.risk.try(&.key) || "")
    end

    private def status(row : Reviews::Listing::Row) : Policy::Status?
      row.target.try { |target| @standing[target.id.not_nil!]? }
    end

    # What the row says about approval, and whether that is good news.
    private def approval(row : Reviews::Listing::Row) : {String, Bool}
      return {"", false} unless status = status(row)
      return {status.waived? ? "None needed" : "Approved", true} if status.satisfied?
      {"Needs #{status.waiting_for}", false}
    end

    PROOF_WORDS = {
      Proof::BUILDING => {"Being proved", ""}, Proof::TESTING => {"Being proved", ""},
      Proof::PROVED => {"Proved", "ok"}, Proof::UNPROVED => {"Not proved", "bad"},
    }

    # What the row says about the proof of the revision it shows, and its tone: "ok", "bad" or "".
    private def proof(row : Reviews::Listing::Row) : {String, String}
      state = status(row).try(&.proven.state) || return {"", ""}
      PROOF_WORDS[state]? || {"", ""}
    end

    private def row(row : Reviews::Listing::Row)
      review = row.review
      proof, proof_tone = proof(row)
      revision = row.revision
      risk = row.risk
      approval, approved = approval(row)
      {
        "approval"    => approval,
        "approved"    => approved,
        "proof"       => proof,
        "proof_tone"  => proof_tone,
        "conflicts"   => row.conflicts && row.target ? "Conflicts with #{review.base_ref}" : "",
        "risk"        => risk.try(&.key) || "",
        "risk_label"  => risk.try(&.label) || "",
        "note"        => note(row),
        "href"        => "/#{@organization.slug}/reviews/#{review.number}",
        "label"       => review.label,
        "title"       => review.title,
        "author"      => review.author_name,
        "initials"    => Glance.initials(review.author_name),
        "ago"         => Glance.ago(review.updated_at),
        "updated_iso" => review.updated_at.try(&.to_rfc3339) || "",
        "agent"       => review.by_agent?,
        "repository"  => row.repository.name,
        "revision"    => revision.try(&.label) || "",
        "state"       => revision.try(&.state) || Revision::PENDING,
        "files"       => revision.try(&.files_count) || 0,
        "additions"   => revision.try(&.additions) || 0,
        "deletions"   => revision.try(&.deletions) || 0,
        "updated_at"  => review.updated_at,
      }
    end

    # The risk's reason names files, so it is shown only to someone who sees every file of that revision.
    private def note(row : Reviews::Listing::Row) : String
      rated = row.rated || return ""
      @visibility.on(row.review).sees?(row.repository, rated) ? (rated.note || "") : ""
    end
  end
end
