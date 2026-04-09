# frozen_string_literal: true

class CreateGitHubFeedStates < ActiveRecord::Migration[7.2]
  def change
    create_table :github_feed_states do |t|
      t.string :feed_url, null: false
      t.string :etag

      t.timestamps
    end

    add_index :github_feed_states, :feed_url, unique: true
  end
end
