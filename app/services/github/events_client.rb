# frozen_string_literal: true

require "json"

module GitHub
  # HTTP client for the public GitHub events feed with explicit rate-limit handling.
  #
  # Env: +GITHUB_EVENTS_URL+, +HTTP_CONNECT_TIMEOUT+, +HTTP_READ_TIMEOUT+,
  # +GITHUB_HTTP_MAX_RETRIES+, optional +GITHUB_HTTP_USER_AGENT+.
  class EventsClient
    class Error < StandardError; end
    class HttpError < Error; end
    class RateLimitRetriesExceeded < Error; end
    class InvalidJsonError < Error; end

    class Response
      attr_reader :status, :events, :etag, :rate_limit, :not_modified

      def initialize(status:, events: nil, etag: nil, rate_limit: nil, not_modified: false)
        @status = status
        @events = events
        @etag = etag
        @rate_limit = rate_limit
        @not_modified = not_modified
      end
    end

    DEFAULT_EVENTS_URL = "https://api.github.com/events"
    MAX_RETRY_AFTER_SECONDS = 600

    attr_reader :feed_url

    def initialize(
      events_url: ENV.fetch("GITHUB_EVENTS_URL", DEFAULT_EVENTS_URL),
      connect_timeout: Float(ENV.fetch("HTTP_CONNECT_TIMEOUT", 5)),
      read_timeout: Float(ENV.fetch("HTTP_READ_TIMEOUT", 15)),
      max_rate_limit_retries: Integer(ENV.fetch("GITHUB_HTTP_MAX_RETRIES", 5)),
      user_agent: ENV.fetch("GITHUB_HTTP_USER_AGENT", "github-event-ingestor"),
      sleeper: Kernel.method(:sleep),
      logger: Rails.logger
    )
      @feed_url = events_url.to_s
      @max_rate_limit_retries = max_rate_limit_retries
      @sleeper = sleeper
      @logger = logger
      base_url, @path = self.class.split_events_url(@feed_url)
      @connection = Faraday.new(url: base_url) do |f|
        f.headers["Accept"] = "application/vnd.github+json"
        f.headers["User-Agent"] = user_agent
        f.options.open_timeout = connect_timeout
        f.options.timeout = read_timeout
        f.adapter Faraday.default_adapter
      end
    end

    # @param etag [String, nil] optional +If-None-Match+ value from a prior +ETag+ response header
    # @return [Response]
    def fetch(etag: nil)
      rate_limit_attempts = 0
      loop do
        response = @connection.get(@path) do |req|
          req.headers["If-None-Match"] = etag if etag.present?
        end

        case response.status
        when 200
          return build_ok(response)
        when 304
          return build_not_modified(response, etag)
        when 429
          rate_limit_attempts += 1
          if rate_limit_attempts > @max_rate_limit_retries
            raise RateLimitRetriesExceeded,
                  "GitHub returned 429 after #{@max_rate_limit_retries} retries"
          end

          seconds = retry_after_seconds(response)
          log_rate_limit_backoff(seconds, rate_limit_attempts)
          @sleeper.call(seconds)
        else
          raise HttpError, "Unexpected HTTP #{response.status}: #{response.body.to_s.byteslice(0, 500)}"
        end
      end
    end

    def self.split_events_url(events_url)
      uri = URI.parse(events_url.to_s)
      base = "#{uri.scheme}://#{uri.host}"
      if uri.port && ((uri.scheme == "http" && uri.port != 80) || (uri.scheme == "https" && uri.port != 443))
        base += ":#{uri.port}"
      end
      path = uri.path.presence || "/"
      path += "?#{uri.query}" if uri.query.present?
      [ base, path ]
    end

    private

    def build_ok(response)
      body = response.body.to_s
      begin
        parsed = JSON.parse(body)
      rescue JSON::ParserError => e
        log_invalid_response_body(body, "JSON::ParserError: #{e.message}")
        raise InvalidJsonError, e.message
      end

      unless parsed.is_a?(Array)
        log_invalid_response_body(body, "expected JSON array, got #{parsed.class}")
        raise InvalidJsonError, "Expected JSON array, got #{parsed.class}"
      end

      Response.new(
        status: 200,
        events: parsed,
        etag: extract_header(response.headers, "etag"),
        rate_limit: RateLimitInfo.from_response(response),
        not_modified: false
      )
    end

    def build_not_modified(response, prior_etag)
      Response.new(
        status: 304,
        events: nil,
        etag: prior_etag,
        rate_limit: RateLimitInfo.from_response(response),
        not_modified: true
      )
    end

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

    def log_rate_limit_backoff(seconds, attempt)
      @logger&.info(
        "[github.events] rate limited (429), sleeping #{seconds}s before retry " \
        "(attempt #{attempt}/#{@max_rate_limit_retries})"
      )
    end

    def log_invalid_response_body(body, hint)
      preview = body.to_s.byteslice(0, 240)
      preview = preview.to_s.gsub(/\s+/, " ")
      @logger&.warn("[github.events] invalid_events_json #{hint} body_preview=#{preview.inspect}")
    end
  end
end
