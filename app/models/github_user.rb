# frozen_string_literal: true

# Cached GitHub user JSON from +GET+ +actor.url+ (or equivalent) keyed by GitHub user id.
class GitHubUser < ApplicationRecord
  self.table_name = "github_users"

  # Uniqueness enforced by DB; concurrent inserts may raise +RecordNotUnique+.
  validates :github_id, presence: true
  validate :payload_must_be_object

  private

  def payload_must_be_object
    errors.add(:payload, "must be a JSON object") unless payload.is_a?(Hash)
  end
end
