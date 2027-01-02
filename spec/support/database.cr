# The test database (`vintage_test_db`, migrated with `azu db:migrate --env test`).
module Database
  TABLES = %w[users identities settings organizations memberships teams team_members repositories webhook_deliveries reviews revisions revision_files claims approvals threads comments agent_tasks agents agent_repositories landings landing_batches checks landing_events notifications proofs agent_strikes bisections draft_comments review_batches review_conflicts conflict_resolutions conflict_suggestions check_runs dashboard_sessions dashboard_changes]

  def self.clean : Nil
    VintageDB.exec("TRUNCATE #{TABLES.join(", ")} RESTART IDENTITY CASCADE")
  end
end
