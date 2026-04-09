# frozen_string_literal: true

# Cached GitHub repository JSON from +GET+ +repo.url+ keyed by GitHub repository id.
class GitHubRepository < ApplicationRecord
  self.table_name = "github_repositories"

  validates :github_id, presence: true
  validate :payload_must_be_object

  private

  def payload_must_be_object
    errors.add(:payload, "must be a JSON object") unless payload.is_a?(Hash)
  end
end
