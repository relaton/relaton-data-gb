# frozen_string_literal: true

require "net/http"
require "uri"

module GbFetcher
  # Thin GET with a crawler UA, a connection per attempt, and a small retry
  # budget. The openstd portal answers slowly (seconds per page) and
  # occasionally resets; three tries over a growing wait is plenty.
  module Http
    USER_AGENT = "Mozilla/5.0 (X11; Linux x86_64) relaton-data-gb crawler".freeze
    RETRIES = 3
    OPEN_TIMEOUT = 30
    READ_TIMEOUT = 180

    module_function

    # @param url [String]
    # @return [String] the response body
    def get(url)
      uri = URI(url)
      RETRIES.times do |i|
        begin
          res = http_get(uri)
          return res.body if res.is_a?(Net::HTTPSuccess)

          raise "HTTP #{res.code} for #{url}"
        rescue StandardError
          raise if i == RETRIES - 1

          sleep(2**i)
        end
      end
    end

    def http_get(uri)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                      open_timeout: OPEN_TIMEOUT,
                      read_timeout: READ_TIMEOUT) do |http|
        req = Net::HTTP::Get.new(uri)
        req["User-Agent"] = USER_AGENT
        http.request(req)
      end
    end
  end
end
