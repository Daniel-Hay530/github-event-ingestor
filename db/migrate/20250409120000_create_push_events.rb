# frozen_string_literal: true

class CreatePushEvents < ActiveRecord::Migration[7.2]
  def change
    create_table :push_events do |t|
      t.string :github_event_id, null: false
      t.jsonb :raw_payload, null: false
      t.timestamps
    end

    add_index :push_events, :github_event_id, unique: true
  end
end
