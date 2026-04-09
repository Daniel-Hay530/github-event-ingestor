# frozen_string_literal: true

require "test_helper"

module GitHub
  class PushEventsIngestorTest < ActiveSupport::TestCase
    setup do
      @url = "https://api.example.test/events"
    end

    test "persists only PushEvent payloads" do
      body = [
        { "id" => "1", "type" => "WatchEvent" },
        {
          "id" => "2",
          "type" => "PushEvent",
          "actor" => { "login" => "a" },
          "repo" => {
            "id" => 99,
            "name" => "demo",
            "url" => "https://api.github.com/repos/acme/demo"
          },
          "payload" => {
            "push_id" => 55,
            "ref" => "refs/heads/main",
            "head" => "abc123",
            "before" => "def456"
          }
        }
      ].to_json

      stub_request(:get, @url).to_return(
        status: 200,
        body: body,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      result = build_ingestor(client).run

      assert_equal 2, result.fetched
      assert_equal 1, result.push_event_candidates
      assert_equal 1, result.inserted
      assert_equal 0, result.skipped_duplicate

      rows = PushEvent.order(:github_event_id)
      assert_equal 1, rows.size
      row = rows.first
      assert_equal "2", row.github_event_id
      assert_equal "PushEvent", row.raw_payload["type"]
      assert_equal 99, row.github_repository_id
      assert_equal "acme/demo", row.repository_full_name
      assert_equal 55, row.github_push_id
      assert_equal "refs/heads/main", row.git_ref
      assert_equal "abc123", row.head_sha
      assert_equal "def456", row.before_sha
      assert result.success?
      assert result.run_id.present?
      assert result.duration_ms.is_a?(Integer)
    end

    test "second run does not insert duplicate github_event_id" do
      body = [ { "id" => "99", "type" => "PushEvent", "repo" => {} } ].to_json
      stub_request(:get, @url).to_return(
        status: 200,
        body: body,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      ingestor = build_ingestor(client)

      r1 = ingestor.run
      assert_equal 1, r1.inserted

      r2 = ingestor.run
      assert_equal 1, r2.skipped_duplicate
      assert_equal 0, r2.inserted
      assert_equal 1, PushEvent.count
    end

    test "duplicate github_event_id in same response only inserts once" do
      dup = {
        "id" => "same",
        "type" => "PushEvent",
        "repo" => { "id" => 1, "url" => "https://api.github.com/repos/a/b" },
        "payload" => { "push_id" => 1, "ref" => "refs/heads/x", "head" => "a", "before" => "b" }
      }
      body = [ dup, dup.deep_dup ].to_json

      stub_request(:get, @url).to_return(
        status: 200,
        body: body,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      result = build_ingestor(client).run

      assert_equal 1, result.inserted
      assert_equal 1, result.skipped_duplicate
      assert_equal 1, PushEvent.count
    end

    test "304 not modified yields no inserts" do
      stub_request(:get, @url).to_return(status: 304, body: "")

      client = EventsClient.new(events_url: @url, logger: nil)
      result = build_ingestor(client).run

      assert result.not_modified
      assert_equal 0, result.inserted
      assert_equal 0, PushEvent.count
      assert result.success?
    end

    test "stores ETag after 200 and uses If-None-Match so second run can be 304" do
      etag = "\"feed-etag-1\""
      body = [
        {
          "id" => "e1",
          "type" => "PushEvent",
          "repo" => { "id" => 1, "url" => "https://api.github.com/repos/a/b" },
          "payload" => { "push_id" => 1, "ref" => "refs/heads/main", "head" => "a", "before" => "b" }
        }
      ].to_json

      stub_request(:get, @url).to_return(
        {
          status: 200,
          body: body,
          headers: {
            "Content-Type" => "application/json",
            "ETag" => etag,
            "X-RateLimit-Limit" => "60",
            "X-RateLimit-Remaining" => "59",
            "X-RateLimit-Reset" => "1700000000"
          }
        },
        {
          status: 304,
          body: "",
          headers: {
            "X-RateLimit-Limit" => "60",
            "X-RateLimit-Remaining" => "58",
            "X-RateLimit-Reset" => "1700000000"
          }
        }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      ingestor = build_ingestor(client)

      r1 = ingestor.run
      assert_equal 1, r1.inserted
      assert_equal etag, GitHubFeedState.find_by!(feed_url: @url).etag

      r2 = ingestor.run
      assert r2.not_modified
      assert_equal 0, r2.inserted
      assert_equal 1, PushEvent.count
    end

    test "invalid events JSON from API yields failed result without raising" do
      stub_request(:get, @url).to_return(
        status: 200,
        body: "not-json",
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      result = build_ingestor(client).run

      assert_not result.success?
      assert_equal "GitHub::EventsClient::InvalidJsonError", result.error_class
    end

    private

    def build_ingestor(client)
      PushEventsIngestor.new(client: client, logger: nil, enrichment: nil)
    end
  end
end
