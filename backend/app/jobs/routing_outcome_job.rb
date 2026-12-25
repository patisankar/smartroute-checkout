require "net/http"
require "json"
require "timeout"

class RoutingOutcomeJob < ApplicationJob
  class DeliveryError < StandardError; end

  queue_as :default
  retry_on IOError, SystemCallError, Timeout::Error, DeliveryError, wait: 30.seconds, attempts: 5

  def perform(attempt_id)
    attempt = PaymentAttempt.find_by(id: attempt_id)
    return unless attempt

    uri = URI("#{ENV.fetch('ML_URL', 'http://localhost:8000')}/outcomes")
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "X-Service-Token" => ENV.fetch("ML_SERVICE_TOKEN", ""))
    request.body = JSON.generate(
      attempt_id: attempt.id,
      provider: attempt.provider_key,
      amount_cents: attempt.amount_cents,
      currency: attempt.currency,
      country: attempt.checkout_context.fetch("country", "US"),
      merchant_category: attempt.checkout_context.fetch("merchant_category", "retail"),
      payment_method: attempt.checkout_context.fetch("payment_method", "card"),
      channel: attempt.checkout_context.fetch("channel", "web"),
      succeeded: attempt.succeeded?,
      latency_ms: attempt.latency_ms,
      fee_cents: attempt.fee_cents,
      propensity: attempt.routing_decision.fetch("selected_provider_propensity", 1.0)
    )
    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 0.5, read_timeout: 1.0) { |http| http.request(request) }
    raise DeliveryError, "ML /outcomes returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
  end
end
