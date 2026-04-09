# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.2].define(version: 2025_04_12_120000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "github_feed_states", force: :cascade do |t|
    t.string "feed_url", null: false
    t.string "etag"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["feed_url"], name: "index_github_feed_states_on_feed_url", unique: true
  end

  create_table "github_repositories", force: :cascade do |t|
    t.bigint "github_id", null: false
    t.string "full_name"
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["github_id"], name: "index_github_repositories_on_github_id", unique: true
  end

  create_table "github_users", force: :cascade do |t|
    t.bigint "github_id", null: false
    t.string "login"
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["github_id"], name: "index_github_users_on_github_id", unique: true
  end

  create_table "push_events", force: :cascade do |t|
    t.string "github_event_id", null: false
    t.jsonb "raw_payload", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "github_repository_id"
    t.string "repository_full_name"
    t.bigint "github_push_id"
    t.string "git_ref"
    t.string "head_sha"
    t.string "before_sha"
    t.index ["github_event_id"], name: "index_push_events_on_github_event_id", unique: true
    t.index ["github_repository_id"], name: "index_push_events_on_github_repository_id"
  end
end
