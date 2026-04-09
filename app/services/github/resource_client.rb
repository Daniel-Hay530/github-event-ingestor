# frozen_string_literal: true

require "json"

module GitHub
  # GET JSON from arbitrary GitHub API URLs (+actor.url+, +repo.url+) with the same 429 / +Retry-After+ behavior as +EventsClient+.
  class ResourceClient
    class Error < StandardError; end
    class RateLimitRetriesExceeded < Error; end

    MAX_RETRY_AFTER_SECONDS = EventsClient::MAX_RETRY_AFTER_SECONDS

    def initialize(
      connect_timeout: Float(ENV.fetch("HTTP_CONNECT_TIMEOUT", 5)),
      read_timeout: Float(ENV.fetch("HTTP_READ_TIMEOUT", 15)),
      max_rate_limit_retries: Integer(ENV.fetch("GITHUB_HTTP_MAX_RETRIES", 5)),
      user_agent: ENV.fetch("GITHUB_HTTP_USER_AGENT", "github-event-ingestor"),
      sleeper: Kernel.method(:sleep),
      logger: Rails.logger
    )
      @max_rate_limit_retries = max_rate_limit_retries
      @sleeper = sleeper
      @logger = logger
      @connection = Faraday.new do |f|
        f.headers["Accept"] = "application/vnd.github+json"
        f.headers["User-Agent"] = user_agent
        f.options.open_timeout = connect_timeout
        f.options.timeout = read_timeout
        f.adapter Faraday.default_adapter
      end
    end

    # @return [Hash, nil] parsed JSON object, or +nil+ on 404 / error / invalid JSON
    def get_json(url)
      return if url.blank?

      uri = URI.parse(url.to_s)
      return unless uri.scheme.in?(%w[http https])

      url = uri.to_s
      rate_limit_attempts = 0
      loop do
        response = @connection.get(url)

        case response.status
        when 200
          body = response.body.to_s
          parsed = JSON.parse(body)
          return parsed if parsed.is_a?(Hash)

          @logger&.warn("[github.resource] expected JSON object from #{url}, got #{parsed.class}")
          return nil
        when 404
          @logger&.warn("[github.resource] 404 #{url}")
          return nil
        when 429
          rate_limit_attempts += 1
          if rate_limit_attempts > @max_rate_limit_retries
            @logger&.error("[github.resource] 429 exceeded retries for #{url}")
            raise RateLimitRetriesExceeded, "429 after #{@max_rate_limit_retries} retries for #{url}"
          end

          seconds = retry_after_seconds(response)
          @logger&.info(
            "[github.resource] 429, sleeping #{seconds}s (attempt #{rate_limit_attempts}/#{@max_rate_limit_retries})"
          )
          @sleeper.call(seconds)
        else
          @logger&.warn("[github.resource] HTTP #{response.status} #{url}")
          return nil
        end
      end
    rescue JSON::ParserError => e
      @logger&.warn("[github.resource] invalid JSON #{url}: #{e.message}")
      nil
    rescue RateLimitRetriesExceeded
      raise
    rescue StandardError => e
      @logger&.warn("[github.resource] #{e.class}: #{e.message}")
      nil
    end

    private

    def retry_after_seconds(response)
      raw = extract_header(response.headers, "retry-after")
      return 1 if raw.blank?

      seconds = if raw.match?(/^\d+$/)
        Integer(raw)
      else
        begin
          (Time.httpdate(raw) - Time.now).to_i
        rescue ArgumentError
          1
        end
      end

      seconds = 1 if seconds < 1
      [ seconds, MAX_RETRY_AFTER_SECONDS ].min
    end

    def extract_header(headers, name)
      return if headers.blank?

      key = headers.keys.find { |k| k.to_s.downcase == name.downcase }
      key ? headers[key] : nil
    end
  end
end
