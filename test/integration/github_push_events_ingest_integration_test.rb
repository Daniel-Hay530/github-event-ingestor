# frozen_string_literal: true

require "test_helper"

# End-to-end ingest + enrichment against PostgreSQL (same DB as `docker compose run --rm test` and CI).
# HTTP is stubbed with WebMock; no live GitHub calls.
class GitHubPushEventsIngestIntegrationTest < ActiveSupport::TestCase
  setup do
    @events_url = "https://api.integration.test/events"
    @repo_url = "https://api.github.com/repos/acme/widget"
    @actor_url = "https://api.github.com/users/bob"
  end

  test "ingest run persists PushEvent and enrichment rows for one feed batch" do
    feed = [
      { "id" => "w1", "type" => "WatchEvent" },
      {
        "id" => "p-integration-1",
        "type" => "PushEvent",
        "actor" => { "id" => 42, "url" => @actor_url },
        "repo" => { "id" => 100, "url" => @repo_url },
        "payload" => {
          "push_id" => 9,
          "ref" => "refs/heads/main",
          "head" => "aaa111",
          "before" => "bbb222"
        }
      }
    ].to_json

    stub_request(:get, @events_url).to_return(
      status: 200,
      body: feed,
      headers: {
        "Content-Type" => "application/json",
        "ETag" => "\"integration-etag\"",
        "X-RateLimit-Limit" => "60",
        "X-RateLimit-Remaining" => "55",
        "X-RateLimit-Reset" => "1700000000"
      }
    )
    stub_request(:get, @actor_url).to_return(
      status: 200,
      body: { "id" => 42, "login" => "bob" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    stub_request(:get, @repo_url).to_return(
      status: 200,
      body: { "id" => 100, "full_name" => "acme/widget" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )

    client = GitHub::EventsClient.new(events_url: @events_url, logger: nil)
    enrichment = GitHub::EnrichmentService.new(
      api: GitHub::ResourceClient.new(logger: nil),
      logger: nil,
      min_interval_ms: 0
    )
    result = GitHub::PushEventsIngestor.new(client: client, enrichment: enrichment, logger: nil).run

    assert result.success?, "expected success, got #{result.inspect}"
    assert_equal 2, result.fetched
    assert_equal 1, result.inserted

    row = PushEvent.find_by!(github_event_id: "p-integration-1")
    assert_equal "PushEvent", row.raw_payload["type"]
    assert_equal 100, row.github_repository_id
    assert_equal "acme/widget", row.repository_full_name
    assert_equal "refs/heads/main", row.git_ref
    assert_equal "aaa111", row.head_sha

    assert_equal 42, GitHubUser.find_by!(github_id: 42).github_id
    assert_equal "bob", GitHubUser.find_by!(github_id: 42).login
    assert_equal 100, GitHubRepository.find_by!(github_id: 100).github_id
    assert_equal "acme/widget", GitHubRepository.find_by!(github_id: 100).full_name

    assert_equal "\"integration-etag\"", GitHubFeedState.find_by!(feed_url: @events_url).etag
  end
end
