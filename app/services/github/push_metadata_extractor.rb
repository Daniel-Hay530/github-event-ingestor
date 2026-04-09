# frozen_string_literal: true

module GitHub
  # Maps a GitHub public feed event hash (type PushEvent) into structured columns for +push_events+.
  #
  # Repository identity: we persist GitHub's numeric +repo.id+ as +github_repository_id+ (stable for joins).
  # +repository_full_name+ is +owner/repo+ when it can be derived from +repo.url+ (+https://api.github.com/repos/owner/repo+).
  # Push details come from the nested +payload+ object (+ref+, +head+, +before+, +push_id+).
  class PushMetadataExtractor
    REPO_URL_FULL_NAME = %r{/repos/([^/]+/[^/]+)\z}.freeze

    def self.call(raw_event)
      new(raw_event).to_h
    end

    def initialize(raw_event)
      @event = raw_event.is_a?(Hash) ? raw_event : {}
      @repo = @event["repo"].is_a?(Hash) ? @event["repo"] : {}
      @payload = @event["payload"].is_a?(Hash) ? @event["payload"] : {}
    end

    def to_h
      {
        github_repository_id: integer_or_nil(@repo["id"]),
        repository_full_name: derive_full_name,
        github_push_id: integer_or_nil(@payload["push_id"]),
        git_ref: string_or_nil(@payload["ref"]),
        head_sha: string_or_nil(@payload["head"]),
        before_sha: string_or_nil(@payload["before"])
      }
    end

    private

    def derive_full_name
      url = @repo["url"].to_s
      m = url.match(REPO_URL_FULL_NAME)
      return m[1] if m

      nil
    end

    def integer_or_nil(value)
      return if value.nil?

      Integer(value)
    rescue ArgumentError, TypeError
      nil
    end

    def string_or_nil(value)
      s = value.presence
      s&.to_s
    end
  end
end
