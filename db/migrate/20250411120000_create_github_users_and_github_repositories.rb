# frozen_string_literal: true

class CreateGitHubUsersAndGitHubRepositories < ActiveRecord::Migration[7.2]
  def change
    create_table :github_users do |t|
      t.bigint :github_id, null: false
      t.string :login
      t.jsonb :payload, null: false, default: {}
      t.timestamps
    end
    add_index :github_users, :github_id, unique: true

    create_table :github_repositories do |t|
      t.bigint :github_id, null: false
      t.string :full_name
      t.jsonb :payload, null: false, default: {}
      t.timestamps
    end
    add_index :github_repositories, :github_id, unique: true
  end
end
