# frozen_string_literal: true

class AddStructuredColumnsToPushEvents < ActiveRecord::Migration[7.2]
  def change
    add_column :push_events, :github_repository_id, :bigint
    add_column :push_events, :repository_full_name, :string
    add_column :push_events, :github_push_id, :bigint
    add_column :push_events, :git_ref, :string
    add_column :push_events, :head_sha, :string
    add_column :push_events, :before_sha, :string

    add_index :push_events, :github_repository_id

    reversible do |dir|
      dir.up { backfill_from_raw_payload }
    end
  end

  private

  def backfill_from_raw_payload
    execute <<~SQL.squish
      UPDATE push_events SET
        github_repository_id = CASE
          WHEN (raw_payload->'repo'->>'id') ~ '^[0-9]+$' THEN (raw_payload->'repo'->>'id')::bigint
          ELSE NULL
        END,
        repository_full_name = NULLIF(
          substring(raw_payload->'repo'->>'url' from '.*/repos/(.+)$'),
          ''
        ),
        github_push_id = CASE
          WHEN (raw_payload->'payload'->>'push_id') ~ '^[0-9]+$' THEN (raw_payload->'payload'->>'push_id')::bigint
          ELSE NULL
        END,
        git_ref = NULLIF(raw_payload->'payload'->>'ref', ''),
        head_sha = NULLIF(raw_payload->'payload'->>'head', ''),
        before_sha = NULLIF(raw_payload->'payload'->>'before', '')
    SQL
  end
end
