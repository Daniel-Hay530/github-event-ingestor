# frozen_string_literal: true

module GitHub
  # Resolves +actor+ and +repo+ URLs from PushEvent JSON, persists one row per GitHub id, skips existing rows (no re-fetch).
  #
  # Policy: **404** → log + skip. **429** after max retries on a URL → log + skip that actor/repo (ingest continues).
  # Other HTTP / JSON errors → log + skip that resource.
  #
  # Optional **spacing between enrichment GETs** (+GITHUB_ENRICHMENT_MIN_INTERVAL_MS+, default +0+): reduces burst traffic
  # when many distinct actor/repo ids appear in one batch (anonymous API limits).
  class EnrichmentService
    def initialize(
      api: ResourceClient.new,
      logger: Rails.logger,
      min_interval_ms: nil,
      sleeper: Kernel.method(:sleep),
      clock: nil
    )
      @api = api
      @logger = logger
      ms = min_interval_ms.nil? ? Integer(ENV.fetch("GITHUB_ENRICHMENT_MIN_INTERVAL_MS", 0)) : Integer(min_interval_ms)
      @min_interval_s = [ ms, 0 ].max / 1000.0
      @sleeper = sleeper
      @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      @next_enrichment_at = 0.0
    end

    # @param push_events [Array<Hash>] raw feed events with +type+ PushEvent
    def enrich_batch(push_events)
      seen_users = {}
      seen_repos = {}

      Array(push_events).each do |event|
        next unless event.is_a?(Hash) && event["type"] == "PushEvent"

        enrich_actor(event["actor"], seen_users)
        enrich_repository(event["repo"], seen_repos)
      end
    end

    private

    def enrich_actor(actor, seen)
      return unless actor.is_a?(Hash)
      return if actor["id"].blank? || actor["url"].blank?

      gid = Integer(actor["id"])
      return if seen[gid]
      seen[gid] = true

      return if GitHubUser.exists?(github_id: gid)

      throttle_before_enrichment_get
      doc = @api.get_json(actor["url"].to_s)
      throttle_after_enrichment_get
      return if doc.blank?

      GitHubUser.create!(
        github_id: gid,
        login: doc["login"].presence,
        payload: doc
      )
    rescue ArgumentError, TypeError
      nil
    rescue ActiveRecord::RecordNotUnique
      nil
    rescue ResourceClient::RateLimitRetriesExceeded => e
      @logger&.error("[github.enrich] actor rate limited: #{e.message}")
    rescue StandardError => e
      @logger&.warn("[github.enrich] actor: #{e.class} #{e.message}")
    end

    def enrich_repository(repo, seen)
      return unless repo.is_a?(Hash)
      return if repo["id"].blank? || repo["url"].blank?

      gid = Integer(repo["id"])
      return if seen[gid]
      seen[gid] = true

      return if GitHubRepository.exists?(github_id: gid)

      throttle_before_enrichment_get
      doc = @api.get_json(repo["url"].to_s)
      throttle_after_enrichment_get
      return if doc.blank?

      GitHubRepository.create!(
        github_id: gid,
        full_name: doc["full_name"].presence,
        payload: doc
      )
    rescue ArgumentError, TypeError
      nil
    rescue ActiveRecord::RecordNotUnique
      nil
    rescue ResourceClient::RateLimitRetriesExceeded => e
      @logger&.error("[github.enrich] repository rate limited: #{e.message}")
    rescue StandardError => e
      @logger&.warn("[github.enrich] repository: #{e.class} #{e.message}")
    end

    def throttle_before_enrichment_get
      return if @min_interval_s <= 0.0

      now = @clock.call
      return if now >= @next_enrichment_at

      @sleeper.call(@next_enrichment_at - now)
    end

    def throttle_after_enrichment_get
      return if @min_interval_s <= 0.0

      @next_enrichment_at = @clock.call + @min_interval_s
    end
  end
end
