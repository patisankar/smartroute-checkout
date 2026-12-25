require "net/http"
require "json"

class ProviderExecutionError < StandardError; end

# Java rejected the request itself (validation, unknown provider, provider mismatch).
# Retrying the identical request cannot succeed, so this is a terminal failure.
class ProviderRejectedError < ProviderExecutionError; end

class ProviderExecutionClient
  def execute(attempt_id:, provider_key:, amount_cents:, currency:, country:, merchant_category:, payment_method:, channel:)
    base_uri = URI(ENV.fetch("JAVA_EXECUTION_URL", "http://localhost:8081"))
    uri = base_uri + "/internal/v1/provider-executions"
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    request["X-Service-Token"] = service_token
    request.body = JSON.generate(
      payment_attempt_id: attempt_id,
      provider_key: provider_key,
      amount_cents: amount_cents,
      currency: currency,
      country: country,
      merchant_category: merchant_category,
      payment_method: payment_method,
      channel: channel
    )

    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 0.3, read_timeout: 1.0, write_timeout: 0.3) do |http|
      http.request(request)
    end
    unless response.is_a?(Net::HTTPSuccess)
      code = response.code.to_i
      # 401/403 mean misconfiguration, 408/429 are transient: those stay retryable (unknown).
      terminal = code.between?(400, 499) && ![401, 403, 408, 429].include?(code)
      raise (terminal ? ProviderRejectedError : ProviderExecutionError), "Java execution service returned HTTP #{code}"
    end

    payload = JSON.parse(response.body)
    {
      status: payload.fetch("status"),
      reference: payload.fetch("provider_reference"),
      latency_ms: payload.fetch("latency_ms"),
      fee_cents: payload.fetch("fee_cents")
    }
  rescue ProviderExecutionError
    raise
  rescue IOError, SystemCallError, Timeout::Error, JSON::ParserError, KeyError => error
    raise ProviderExecutionError, "Java execution service unavailable or returned an invalid response: #{error.class}"
  end

  private

  def service_token
    ENV.fetch("JAVA_SERVICE_TOKEN") do
      raise KeyError, "JAVA_SERVICE_TOKEN must be set" if Rails.env.production?

      "local-development-token"
    end
  end
end
