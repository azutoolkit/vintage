# An agent that works through Vintage: a name, the person who supervises it, and the digest of its token.
# The token itself is shown once when it is made and never stored.
class CreateAgents < CQL::Migration(20261219090000_i64)
  def change
    create_table :agents do
      primary :id, Int64, auto_increment: true
      bigint :organization_id
      text :name
      bigint :supervisor_github_id
      text :supervisor_login
      boolean :all_repositories, default: true
      text :token_digest, unique: true
      text :token_hint
      text :state, default: "active"
      text :client, null: true
      text :created_by
      timestamp :last_seen_at, null: true
      timestamp :revoked_at, null: true
      timestamps
      index [:organization_id, :name], unique: true, name: "uq_agents_organization_name"
    end
  end
end
