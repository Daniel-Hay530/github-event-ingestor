# frozen_string_literal: true

namespace :github do
  desc "Fetch public GitHub events and persist PushEvent payloads (idempotent by github_event_id)"
  task ingest_push_events: :environment do
    GitHub::PushEventsIngestor.new.run
  end
end
