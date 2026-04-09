# frozen_string_literal: true

require "test_helper"

class PushEventTest < ActiveSupport::TestCase
  test "valid with github_event_id and raw_payload" do
    e = PushEvent.new(github_event_id: "123", raw_payload: { "type" => "PushEvent" })
    assert_predicate e, :valid?
  end

  test "requires github_event_id" do
    e = PushEvent.new(raw_payload: {})
    assert_not e.valid?
    assert_includes e.errors[:github_event_id], "can't be blank"
  end

  test "raw_payload must be a hash" do
    e = PushEvent.new(github_event_id: "1", raw_payload: nil)
    assert_not e.valid?
    assert_includes e.errors[:raw_payload], "must be a JSON object"
  end

  test "allows empty object payload" do
    e = PushEvent.new(github_event_id: "1", raw_payload: {})
    assert_predicate e, :valid?
  end

  test "github_event_id unique index rejects duplicates" do
    PushEvent.create!(github_event_id: "dup", raw_payload: { "a" => 1 })
    assert_raises(ActiveRecord::RecordNotUnique) do
      PushEvent.create!(github_event_id: "dup", raw_payload: { "b" => 2 })
    end
  end
end
