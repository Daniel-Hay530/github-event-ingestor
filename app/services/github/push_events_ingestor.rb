# frozen_string_literal: true

module GitHub
  # Fetches the public events feed and persists +PushEvent+ payloads idempotently by +github_event_id+.
  class PushEventsIngestor
    Result = Struct.new(
      :fetched,
      :push_event_candidates,
      :inserted,
      :skipped_duplicate,
      :skipped_invalid,
      :not_modified,
      keyword_init: true
    )

    def initialize(client: EventsClient.new, enrichment: :auto, logger: Rails.logger)
      @client = client
      @logger = logger
      @enrichment = build_enrichment(enrichment)
    end

    def run
      response = @client.fetch
      if response.not_modified
        log_not_modified
        return Result.new(
          fetched: 0,
          push_event_candidates: 0,
          inserted: 0,
          skipped_duplicate: 0,
          skipped_invalid: 0,
          not_modified: true
        )
      end

      events = Array(response.events)
      push_types = events.select { |e| e.is_a?(Hash) && e["type"] == "PushEvent" }

      inserted = 0
      skipped_duplicate = 0
      skipped_invalid = 0
      seen_in_batch = {}

      push_types.each do |event|
        gid = extract_github_event_id(event)
        if gid.blank?
          skipped_invalid += 1
          @logger&.warn("[github.ingest] skip push event: missing id")
          next
        end

        if seen_in_batch[gid]
          skipped_duplicate += 1
          next
        end
        seen_in_batch[gid] = true

        if PushEvent.exists?(github_event_id: gid)
          skipped_duplicate += 1
          next
        end

        begin
          attrs = PushMetadataExtractor.call(event)
          PushEvent.create!(attrs.merge(github_event_id: gid, raw_payload: event))
          inserted += 1
        rescue ActiveRecord::RecordNotUnique
          # Rare: concurrent ingest or race with another process; still idempotent.
          skipped_duplicate += 1
        end
      end

      @enrichment&.enrich_batch(push_types)

      log_summary(
        fetched: events.size,
        push_event_candidates: push_types.size,
        inserted: inserted,
        skipped_duplicate: skipped_duplicate,
        skipped_invalid: skipped_invalid
      )

      Result.new(
        fetched: events.size,
        push_event_candidates: push_types.size,
        inserted: inserted,
        skipped_duplicate: skipped_duplicate,
        skipped_invalid: skipped_invalid,
        not_modified: false
      )
    end

    private

    def build_enrichment(mode)
      case mode
      when nil, false
        nil
      when :auto
        if ActiveModel::Type::Boolean.new.cast(ENV.fetch("GITHUB_ENRICHMENT", "true"))
          EnrichmentService.new(logger: @logger)
        end
      else
        mode
      end
    end

    def extract_github_event_id(event)
      event["id"].presence&.to_s
    end

    def log_not_modified
      @logger&.info("[github.ingest] feed not modified (304), nothing to persist")
    end

    def log_summary(fetched:, push_event_candidates:, inserted:, skipped_duplicate:, skipped_invalid:)
      @logger&.info(
        "[github.ingest] fetched=#{fetched} push_events=#{push_event_candidates} " \
        "inserted=#{inserted} skipped_duplicate=#{skipped_duplicate} skipped_invalid=#{skipped_invalid}"
      )
    end
  end
end
