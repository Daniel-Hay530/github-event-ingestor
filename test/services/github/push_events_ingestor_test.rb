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
        { "id" => "2", "type" => "PushEvent", "actor" => { "login" => "a" } }
      ].to_json

      stub_request(:get, @url).to_return(
        status: 200,
        body: body,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      result = PushEventsIngestor.new(client: client, logger: nil).run

      assert_equal 2, result.fetched
      assert_equal 1, result.push_event_candidates
      assert_equal 1, result.inserted
      assert_equal 0, result.skipped_duplicate

      rows = PushEvent.order(:github_event_id)
      assert_equal 1, rows.size
      assert_equal "2", rows.first.github_event_id
      assert_equal "PushEvent", rows.first.raw_payload["type"]
    end

    test "second run does not insert duplicate github_event_id" do
      body = [ { "id" => "99", "type" => "PushEvent", "repo" => {} } ].to_json
      stub_request(:get, @url).to_return(
        status: 200,
        body: body,
        headers: { "Content-Type" => "application/json" }
      )

      client = EventsClient.new(events_url: @url, logger: nil)
      ingestor = PushEventsIngestor.new(client: client, logger: nil)

      r1 = ingestor.run
      assert_equal 1, r1.inserted

      r2 = ingestor.run
      assert_equal 1, r2.skipped_duplicate
      assert_equal 0, r2.inserted
      assert_equal 1, PushEvent.count
    end

    test "304 not modified yields no inserts" do
      stub_request(:get, @url).to_return(status: 304, body: "")

      client = EventsClient.new(events_url: @url, logger: nil)
      result = PushEventsIngestor.new(client: client, logger: nil).run

      assert result.not_modified
      assert_equal 0, result.inserted
      assert_equal 0, PushEvent.count
    end
  end
end
