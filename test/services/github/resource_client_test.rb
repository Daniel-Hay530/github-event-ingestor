# frozen_string_literal: true

require "test_helper"

module GitHub
  class ResourceClientTest < ActiveSupport::TestCase
    test "200 returns parsed Hash" do
      stub_request(:get, "https://api.github.com/repos/foo/bar")
        .to_return(status: 200, body: { "id" => 1, "full_name" => "foo/bar" }.to_json, headers: { "Content-Type" => "application/json" })

      doc = ResourceClient.new(logger: nil).get_json("https://api.github.com/repos/foo/bar")
      assert_equal "foo/bar", doc["full_name"]
    end

    test "404 returns nil" do
      stub_request(:get, "https://api.github.com/repos/missing/x").to_return(status: 404, body: "{}")

      assert_nil ResourceClient.new(logger: nil).get_json("https://api.github.com/repos/missing/x")
    end
  end
end
