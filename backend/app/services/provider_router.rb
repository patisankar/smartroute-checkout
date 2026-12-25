require "net/http"
require "json"
require "securerandom"

class ProviderRouter
  PROVIDERS = %w[northstar bluebank].freeze
  EXPLORATION_RATE = 0.10
  ML_URL = ENV.fetch("ML_URL", "http://localhost:8000")

  def initialize(amount_cents:, currency:, country:, merchant_category:, payment_method:, channel:)
    @features = {
      amount_cents: amount_cents,
      currency: currency,
      country: country,
      merchant_category: merchant_category,
      payment_method: payment_method,
      channel: channel
    }
  end

  def choose
    result = score_with_model
    scores = result&.fetch("scores", nil)
    if scores.present?
      best_provider = scores.max_by { |_key, value| value.to_f }.first
      others = scores.keys - [best_provider]
      explore = others.any? && SecureRandom.random_number < EXPLORATION_RATE
      provider = explore ? others.sample : best_provider
      # Exact selection probability under this policy (uniform over the non-best providers).
      propensity = if others.empty? then 1.0
                   elsif provider == best_provider then 1.0 - EXPLORATION_RATE
                   else EXPLORATION_RATE / others.size
                   end
      reason = provider == best_provider ? "ml_model" : "simulated_exploration"
      return [provider, reason, {
        scores: scores,
        model_version: result["model_version"],
        inputs: @features,
        exploration: explore,
        selected_provider_propensity: propensity
      }]
    end

    [fallback_provider, "rules_fallback", { scores: {}, model_version: nil, inputs: @features, exploration: false, selected_provider_propensity: 1.0 }]
  end

  private

  def score_with_model
    uri = URI("#{ML_URL}/score")
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    request.body = JSON.generate(@features)
    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 0.2, read_timeout: 0.3, write_timeout: 0.2) do |http|
      http.request(request)
    end
    return unless response.is_a?(Net::HTTPSuccess)

    parsed = JSON.parse(response.body)
    parsed.merge("scores" => parsed.fetch("scores").slice(*PROVIDERS))
  rescue IOError, SystemCallError, Timeout::Error, JSON::ParserError, KeyError
    nil
  end

  def fallback_provider
    @features[:amount_cents] < 50_000 ? "northstar" : "bluebank"
  end
end
