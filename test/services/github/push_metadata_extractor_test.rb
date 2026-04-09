# frozen_string_literal: true

require "test_helper"

module GitHub
  class PushMetadataExtractorTest < ActiveSupport::TestCase
    test "extracts repo and payload fields from a typical PushEvent" do
      raw = {
        "id" => "1",
        "type" => "PushEvent",
        "repo" => {
          "id" => 12_962_690,
          "name" => "Hello-World",
          "url" => "https://api.github.com/repos/octocat/Hello-World"
        },
        "payload" => {
          "push_id" => 1_010_582_550,
          "ref" => "refs/heads/main",
          "head" => "headsha1deadbeef",
          "before" => "beforesha2cafebabe"
        }
      }

      h = PushMetadataExtractor.call(raw)

      assert_equal 12_962_690, h[:github_repository_id]
      assert_equal "octocat/Hello-World", h[:repository_full_name]
      assert_equal 1_010_582_550, h[:github_push_id]
      assert_equal "refs/heads/main", h[:git_ref]
      assert_equal "headsha1deadbeef", h[:head_sha]
      assert_equal "beforesha2cafebabe", h[:before_sha]
    end

    test "returns nils when repo or payload are missing" do
      h = PushMetadataExtractor.call({ "type" => "PushEvent" })

      assert_nil h[:github_repository_id]
      assert_nil h[:repository_full_name]
      assert_nil h[:github_push_id]
      assert_nil h[:git_ref]
      assert_nil h[:head_sha]
      assert_nil h[:before_sha]
    end
  end
end
