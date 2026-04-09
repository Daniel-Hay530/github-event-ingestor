# frozen_string_literal: true

require "logger"
require "stringio"
require "test_helper"

module GitHub
  class EventsClientTest < ActiveSupport::TestCase
    setup do
      @base = "https://api.example.test"
      @url = "#{@base}/events"
    end

    test "exposes configured feed_url" do
      client = EventsClient.new(events_url: @url, logger: nil)
      assert_equal @url, client.feed_url
    end

    test "GET returns parsed JSON array and rate limit info" do
      stub_request(:get, @url).to_return(
        status: 200,
        body: [ { "id" => "1" } ].to_json,
        headers: {
          "Content-Type" => "application/json",
          "X-RateLimit-Limit" => "60",
          "X-RateLimit-Remaining" => "59",
          "X-RateLimit-Reset" => "1700000000",
          "ETag" => "\"abc\""
        }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      res = client.fetch

      assert_equal 200, res.status
      assert_equal false, res.not_modified
      assert_equal [ { "id" => "1" } ], res.events
      assert_equal "\"abc\"", res.etag
      assert_equal 60, res.rate_limit.limit
      assert_equal 59, res.rate_limit.remaining
      assert_equal Time.at(1_700_000_000).utc, res.rate_limit.reset_at
    end

    test "429 then 200 retries after Retry-After and succeeds" do
      sleeps = []
      stub_request(:get, @url).to_return(
        { status: 429, headers: { "Retry-After" => "0" } },
        {
          status: 200,
          body: [].to_json,
          headers: { "Content-Type" => "application/json" }
        }
      )

      client = EventsClient.new(
        events_url: @url,
        max_rate_limit_retries: 3,
        logger: nil,
        sleeper: ->(s) { sleeps << s }
      )

      res = client.fetch
      assert_equal 200, res.status
      assert_equal [], res.events
      assert_equal [ 1 ], sleeps # Retry-After 0 clamps to minimum 1s
    end

    test "429 beyond max retries raises RateLimitRetriesExceeded" do
      stub_request(:get, @url).to_return(status: 429, headers: { "Retry-After" => "0" })

      client = EventsClient.new(
        events_url: @url,
        max_rate_limit_retries: 2,
        logger: nil,
        sleeper: ->(_) { }
      )

      assert_raises(EventsClient::RateLimitRetriesExceeded) { client.fetch }
    end

    test "304 Not Modified when ETag unchanged" do
      stub_request(:get, @url)
        .with(headers: { "If-None-Match" => "\"etag-1\"" })
        .to_return(status: 304, body: "")

      client = EventsClient.new(events_url: @url, logger: nil)
      res = client.fetch(etag: "\"etag-1\"")

      assert_equal 304, res.status
      assert res.not_modified
      assert_nil res.events
    end

    test "non-success status raises HttpError" do
      stub_request(:get, @url).to_return(status: 500, body: "oops")

      client = EventsClient.new(events_url: @url, logger: nil)

      error = assert_raises(EventsClient::HttpError) { client.fetch }
      assert_match(/500/, error.message)
    end

    test "invalid JSON raises InvalidJsonError" do
      stub_request(:get, @url).to_return(status: 200, body: "not-json")

      client = EventsClient.new(events_url: @url, logger: nil)

      assert_raises(EventsClient::InvalidJsonError) { client.fetch }
    end

    test "invalid JSON logs a preview before raising" do
      stub_request(:get, @url).to_return(status: 200, body: "not-json")

      log = StringIO.new
      logger = Logger.new(log)
      client = EventsClient.new(events_url: @url, logger: logger)

      assert_raises(EventsClient::InvalidJsonError) { client.fetch }

      assert_match(/invalid_events_json/, log.string)
      assert_match(/not-json/, log.string)
    end

    test "JSON object instead of array raises InvalidJsonError" do
      stub_request(:get, @url).to_return(
        status: 200,
        body: { "error" => "no" }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)

      assert_raises(EventsClient::InvalidJsonError) { client.fetch }
    end
  end
end
