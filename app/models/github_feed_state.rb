# frozen_string_literal: true

# Persists the last successful +ETag+ for the configured GitHub public events feed URL so
# subsequent ingest runs can send +If-None-Match+ and receive +304 Not Modified+ when unchanged.
class GitHubFeedState < ApplicationRecord
  def self.lookup_etag(feed_url)
    return if feed_url.blank?

    find_by(feed_url: feed_url)&.etag
  end

  def self.store_etag!(feed_url, etag)
    return if feed_url.blank? || etag.blank?

    record = find_or_initialize_by(feed_url: feed_url)
    record.etag = etag
    record.save!
  end
end
