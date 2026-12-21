require "cql"

class User
  include CQL::ActiveRecord::Model(Int64)
  db_context VintageDB, :users

  property email : String
  property password_digest : String
  # The GitHub account this person signs in with. Memberships are matched by it.
  property github_id : Int64?
  property login : String?
  property name : String?
  property avatar_url : String?
  # `unified` or `split`: how this person reads diffs.
  property diff_view : String = "unified"
  property created_at : Time?
  property updated_at : Time?

  def initialize(@email : String, @password_digest : String)
  end

  # What the interface calls this person: the GitHub login, or the email of a local account.
  def handle : String
    login.try { |value| "@#{value}" } || email
  end

  def initials : String
    (login || email)[0, 2].upcase
  end
end
