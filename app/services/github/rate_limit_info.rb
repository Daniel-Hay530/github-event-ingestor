# frozen_string_literal: true

module GitHub
  # Parsed GitHub `X-RateLimit-*` headers from a response (core REST API).
  class RateLimitInfo
    attr_reader :limit, :remaining, :reset_at, :used, :resource

    def initialize(limit:, remaining:, reset_at:, used:, resource:)
      @limit = limit
      @remaining = remaining
      @reset_at = reset_at
      @used = used
      @resource = resource
    end

    def self.from_response(response)
      h = response.headers
      reset_epoch = header_int(h, "x-ratelimit-reset")
      new(
        limit: header_int(h, "x-ratelimit-limit"),
        remaining: header_int(h, "x-ratelimit-remaining"),
        reset_at: reset_epoch ? Time.at(reset_epoch).utc : nil,
        used: header_int(h, "x-ratelimit-used"),
        resource: header_string(h, "x-ratelimit-resource")
      )
    end

    def self.header_int(headers, name)
      v = find_header(headers, name)
      v&.to_i
    end

    def self.header_string(headers, name)
      v = find_header(headers, name)
      v&.to_s&.presence
    end

    def self.find_header(headers, name)
      return if headers.blank?

      key = headers.keys.find { |k| k.to_s.downcase == name.downcase }
      key ? headers[key] : nil
    end
    private_class_method :find_header
  end
end
