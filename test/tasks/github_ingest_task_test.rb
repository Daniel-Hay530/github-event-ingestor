# frozen_string_literal: true

require "test_helper"
require "rake"

module GitHub
  class GithubIngestTaskTest < ActiveSupport::TestCase
    setup do
      @saved_url = ENV.fetch("GITHUB_EVENTS_URL", nil)
      ENV["GITHUB_EVENTS_URL"] = @url = "https://api.example.test/events"
      Rails.application.load_tasks
    end

    teardown do
      if @saved_url
        ENV["GITHUB_EVENTS_URL"] = @saved_url
      else
        ENV.delete("GITHUB_EVENTS_URL")
      end
    end

    def invoke_ingest
      Rake::Task["github:ingest_push_events"].reenable
      Rake::Task["github:ingest_push_events"].invoke
    end

    test "ingest task exits 0 when feed is empty" do
      stub_request(:get, @url).to_return(
        status: 200,
        body: [].to_json,
        headers: { "Content-Type" => "application/json" }
      )

      err = assert_raises(SystemExit) { invoke_ingest }
      assert_equal 0, err.status
    end

    test "ingest task exits 1 when API body is not valid JSON" do
      stub_request(:get, @url).to_return(
        status: 200,
        body: "not-json",
        headers: { "Content-Type" => "application/json" }
      )

      err = assert_raises(SystemExit) { invoke_ingest }
      assert_equal 1, err.status
    end
  end
end
