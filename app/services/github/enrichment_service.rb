# frozen_string_literal: true

module GitHub
  # Resolves +actor+ and +repo+ URLs from PushEvent JSON, persists one row per GitHub id, skips existing rows (no re-fetch).
  #
  # Policy: **404** → log + skip. **429** after max retries on a URL → log + skip that actor/repo (ingest continues).
  # Other HTTP / JSON errors → log + skip that resource.
  class EnrichmentService
    def initialize(api: ResourceClient.new, logger: Rails.logger)
      @api = api
      @logger = logger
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

      doc = @api.get_json(actor["url"].to_s)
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

      doc = @api.get_json(repo["url"].to_s)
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
  end
end
