# frozen_string_literal: true

namespace :github do
  desc "Fetch public GitHub events and persist PushEvent payloads (idempotent by github_event_id)"
  task ingest_push_events: :environment do
    result = nil
    begin
      result = GitHub::PushEventsIngestor.new.run
    rescue SystemExit, Interrupt
      raise
    rescue StandardError => e
      Rails.logger.error(
        "[github.ingest] phase=task_abort task=github:ingest_push_events " \
        "error=#{e.class} message=#{e.message}\n#{Array(e.backtrace).join("\n")}"
      )
      exit 1
    end

    # Exit 0 when the run completed without process-level failure; 1 when fetch/parse failed or ingest reported failure.
    exit(result.success? ? 0 : 1)
  end
end
