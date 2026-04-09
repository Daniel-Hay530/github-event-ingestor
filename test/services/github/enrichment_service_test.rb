# frozen_string_literal: true

require "test_helper"

class EnrichmentServiceTest < ActiveSupport::TestCase
  setup do
    @repo_url = "https://api.github.com/repos/acme/demo"
    @actor_url = "https://api.github.com/users/alice"
  end

  test "fetches actor and repo once and persists rows" do
    stub_request(:get, @repo_url).to_return(
      status: 200,
      body: { "id" => 99, "full_name" => "acme/demo", "name" => "demo" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    stub_request(:get, @actor_url).to_return(
      status: 200,
      body: { "id" => 7, "login" => "alice" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )

    push = {
      "type" => "PushEvent",
      "actor" => { "id" => 7, "url" => @actor_url },
      "repo" => { "id" => 99, "url" => @repo_url }
    }

    GitHub::EnrichmentService.new(api: GitHub::ResourceClient.new(logger: nil), logger: nil).enrich_batch([ push ])

    assert_equal 1, GitHubUser.count
    assert_equal 7, GitHubUser.first.github_id
    assert_equal "alice", GitHubUser.first.login

    assert_equal 1, GitHubRepository.count
    assert_equal 99, GitHubRepository.first.github_id
    assert_equal "acme/demo", GitHubRepository.first.full_name
  end

  test "does not HTTP GET when ids already cached" do
    GitHubUser.create!(github_id: 7, login: "cached", payload: { "id" => 7 })
    GitHubRepository.create!(github_id: 99, full_name: "acme/demo", payload: { "id" => 99 })

    push = {
      "type" => "PushEvent",
      "actor" => { "id" => 7, "url" => @actor_url },
      "repo" => { "id" => 99, "url" => @repo_url }
    }

    GitHub::EnrichmentService.new(api: GitHub::ResourceClient.new(logger: nil), logger: nil).enrich_batch([ push ])

    assert_not_requested :get, @actor_url
    assert_not_requested :get, @repo_url
  end

  test "spaces enrichment GETs when min_interval_ms is set" do
    stub_request(:get, @repo_url).to_return(
      status: 200,
      body: { "id" => 99, "full_name" => "acme/demo" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    stub_request(:get, @actor_url).to_return(
      status: 200,
      body: { "id" => 7, "login" => "alice" }.to_json,
      headers: { "Content-Type" => "application/json" }
    )

    push = {
      "type" => "PushEvent",
      "actor" => { "id" => 7, "url" => @actor_url },
      "repo" => { "id" => 99, "url" => @repo_url }
    }

    sleeps = []
    clock_times = [ 0.0, 0.0, 0.05, 0.05 ]
    clock = -> { clock_times.shift or raise "clock overrun" }

    GitHub::EnrichmentService.new(
      api: GitHub::ResourceClient.new(logger: nil),
      logger: nil,
      min_interval_ms: 100,
      sleeper: ->(seconds) { sleeps << seconds },
      clock: clock
    ).enrich_batch([ push ])

    assert_equal 1, sleeps.size
    assert_in_delta 0.05, sleeps.first, 1e-9
  end
end
