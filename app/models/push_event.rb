# frozen_string_literal: true

# Persisted GitHub public feed event when +type+ is +PushEvent+ (raw payload for audit).
class PushEvent < ApplicationRecord
  # Uniqueness is enforced by the DB index (+github_event_id+); ingestion rescues +RecordNotUnique+ for idempotent replays.
  validates :github_event_id, presence: true
  validate :raw_payload_must_be_object

  private

  def raw_payload_must_be_object
    return if raw_payload.is_a?(Hash)

    errors.add(:raw_payload, "must be a JSON object")
  end
end
