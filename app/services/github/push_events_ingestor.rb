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
      :run_id,
      :duration_ms,
      :success,
      :error_class,
      :error_message,
      keyword_init: true
    ) do
      def success?
        success != false
      end
    end

    def initialize(client: EventsClient.new, enrichment: :auto, logger: Rails.logger)
      @client = client
      @logger = logger
      @enrichment = build_enrichment(enrichment)
    end

    def run
      run_id = SecureRandom.hex(8)
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @logger&.info("[github.ingest] run_id=#{run_id} phase=start")

      inner_run(run_id, t0)
    rescue StandardError => e
      duration_ms = elapsed_ms(t0)
      @logger&.error(
        "[github.ingest] run_id=#{run_id} phase=aborted duration_ms=#{duration_ms} " \
        "error=#{e.class} message=#{e.message}\n#{Array(e.backtrace).first(20).join("\n")}"
      )
      fr = failure_result(
        run_id: run_id,
        duration_ms: duration_ms,
        error_class: e.class.name,
        error_message: e.message
      )
      log_phase_summary(fr)
      fr
    end

    private

    def inner_run(run_id, t0)
      prior_etag = GitHubFeedState.lookup_etag(@client.feed_url)
      response = @client.fetch(etag: prior_etag)
      log_events_fetch_context(run_id, response)

      if response.not_modified
        log_not_modified(run_id)
        return finish(
          run_id, t0,
          fetched: 0,
          push_event_candidates: 0,
          inserted: 0,
          skipped_duplicate: 0,
          skipped_invalid: 0,
          not_modified: true
        )
      end

      events = normalize_events_array(response.events, run_id)
      push_types = events.select { |e| e.is_a?(Hash) && e["type"] == "PushEvent" }

      counters = { inserted: 0, skipped_duplicate: 0, skipped_invalid: 0 }
      seen_in_batch = {}
      push_types.each do |event|
        process_one_push_event(event, run_id, seen_in_batch, counters)
      end
      inserted = counters[:inserted]
      skipped_duplicate = counters[:skipped_duplicate]
      skipped_invalid = counters[:skipped_invalid]

      enrich_safely(run_id, push_types)

      # Persist feed ETag only after this batch's push rows and best-effort enrichment,
      # so a crash mid-batch cannot skip re-fetching unprocessed events on the next run.
      GitHubFeedState.store_etag!(@client.feed_url, response.etag) if response.etag.present?

      finish(
        run_id, t0,
        fetched: events.size,
        push_event_candidates: push_types.size,
        inserted: inserted,
        skipped_duplicate: skipped_duplicate,
        skipped_invalid: skipped_invalid,
        not_modified: false
      )
    rescue EventsClient::Error => e
      duration_ms = elapsed_ms(t0)
      @logger&.warn(
        "[github.ingest] run_id=#{run_id} phase=fetch_failed duration_ms=#{duration_ms} " \
        "error=#{e.class} message=#{e.message}"
      )
      fr = Result.new(
        fetched: 0,
        push_event_candidates: 0,
        inserted: 0,
        skipped_duplicate: 0,
        skipped_invalid: 0,
        not_modified: false,
        run_id: run_id,
        duration_ms: duration_ms,
        success: false,
        error_class: e.class.name,
        error_message: e.message
      )
      log_phase_summary(fr)
      fr
    end

    def process_one_push_event(event, run_id, seen_in_batch, counters)
      gid = extract_github_event_id(event)
      if gid.blank?
        counters[:skipped_invalid] += 1
        @logger&.warn("[github.ingest] run_id=#{run_id} skip=missing_event_id")
        return
      end

      if seen_in_batch[gid]
        counters[:skipped_duplicate] += 1
        return
      end
      seen_in_batch[gid] = true

      if PushEvent.exists?(github_event_id: gid)
        counters[:skipped_duplicate] += 1
        return
      end

      attrs = PushMetadataExtractor.call(event)
      PushEvent.create!(attrs.merge(github_event_id: gid, raw_payload: event))
      counters[:inserted] += 1
    rescue ActiveRecord::RecordNotUnique
      counters[:skipped_duplicate] += 1
    rescue StandardError => e
      counters[:skipped_invalid] += 1
      id_hint = gid.presence || event["id"]
      @logger&.warn(
        "[github.ingest] run_id=#{run_id} skip=bad_event github_event_id=#{id_hint.inspect} " \
        "error=#{e.class} message=#{e.message}"
      )
    end

    def normalize_events_array(raw, run_id)
      arr = Array(raw)
      dropped = arr.size - arr.count { |e| e.is_a?(Hash) }
      if dropped.positive?
        @logger&.warn("[github.ingest] run_id=#{run_id} skip=non_object_events count=#{dropped}")
      end
      arr.select { |e| e.is_a?(Hash) }
    end

    def enrich_safely(run_id, push_types)
      @enrichment&.enrich_batch(push_types)
    rescue StandardError => e
      @logger&.warn(
        "[github.ingest] run_id=#{run_id} phase=enrichment_failed error=#{e.class} message=#{e.message}"
      )
    end

    def finish(run_id, t0, fetched:, push_event_candidates:, inserted:, skipped_duplicate:, skipped_invalid:, not_modified:)
      duration_ms = elapsed_ms(t0)
      result = Result.new(
        fetched: fetched,
        push_event_candidates: push_event_candidates,
        inserted: inserted,
        skipped_duplicate: skipped_duplicate,
        skipped_invalid: skipped_invalid,
        not_modified: not_modified,
        run_id: run_id,
        duration_ms: duration_ms,
        success: true,
        error_class: nil,
        error_message: nil
      )
      log_phase_summary(result)
      result
    end

    def failure_result(run_id:, duration_ms:, error_class:, error_message:)
      Result.new(
        fetched: 0,
        push_event_candidates: 0,
        inserted: 0,
        skipped_duplicate: 0,
        skipped_invalid: 0,
        not_modified: false,
        run_id: run_id,
        duration_ms: duration_ms,
        success: false,
        error_class: error_class,
        error_message: error_message
      )
    end

    def elapsed_ms(t0)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000).round
    end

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

    def log_not_modified(run_id)
      @logger&.info("[github.ingest] run_id=#{run_id} phase=not_modified status=304")
    end

    def log_phase_summary(result)
      msg = +(
        "[github.ingest] run_id=#{result.run_id} phase=summary duration_ms=#{result.duration_ms} success=#{result.success?} " \
        "fetched=#{result.fetched} push_events=#{result.push_event_candidates} inserted=#{result.inserted} " \
        "skipped_duplicate=#{result.skipped_duplicate} skipped_invalid=#{result.skipped_invalid} " \
        "not_modified=#{result.not_modified}"
      )
      if result.error_message.present?
        msg << " error_class=#{result.error_class} error_message=#{result.error_message.to_s.truncate(500)}"
      end
      @logger&.info(msg)
    end

    def log_events_fetch_context(run_id, response)
      rl = response.rate_limit
      return if rl.nil?

      # GitHub usually sends X-RateLimit-*; skip a line of nils when stubs omit headers.
      return if rl.limit.nil? && rl.remaining.nil? && rl.reset_at.nil?

      reset = rl.reset_at&.iso8601
      @logger&.info(
        "[github.ingest] run_id=#{run_id} phase=events_fetch " \
        "ratelimit_remaining=#{rl.remaining.inspect} ratelimit_limit=#{rl.limit.inspect} ratelimit_reset=#{reset.inspect}"
      )
    end
  end
end
