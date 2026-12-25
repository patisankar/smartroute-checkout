class IdempotencyConflictError < StandardError; end

class CheckoutService
  COUNTRIES = %w[US CA GB].freeze
  CURRENCIES = %w[USD CAD GBP].freeze
  MERCHANT_CATEGORIES = %w[retail travel digital_goods subscription].freeze
  PAYMENT_METHODS = %w[card wallet].freeze
  CHANNELS = %w[web mobile].freeze

  def initialize(merchant_id:, idempotency_key:, amount_cents:, currency:, country:, merchant_category:, payment_method:, channel:)
    @merchant_id = merchant_id
    @idempotency_key = idempotency_key
    @amount_cents = amount_cents.to_i
    @currency = currency.to_s.upcase
    @country = country.to_s.upcase
    @merchant_category = merchant_category.to_s.downcase
    @payment_method = payment_method.to_s.downcase
    @channel = channel.to_s.downcase
    raise ArgumentError, "Unsupported country" unless COUNTRIES.include?(@country)
    raise ArgumentError, "Unsupported currency" unless CURRENCIES.include?(@currency)
    raise ArgumentError, "Unsupported merchant category" unless MERCHANT_CATEGORIES.include?(@merchant_category)
    raise ArgumentError, "Unsupported payment method" unless PAYMENT_METHODS.include?(@payment_method)
    raise ArgumentError, "Unsupported checkout channel" unless CHANNELS.include?(@channel)
  end

  def call
    existing = PaymentAttempt.find_by(merchant_id: @merchant_id, idempotency_key: @idempotency_key)
    return validate_replay!(existing) if existing

    attempt = PaymentAttempt.create!(
      merchant_id: @merchant_id,
      idempotency_key: @idempotency_key,
      amount_cents: @amount_cents,
      currency: @currency,
      status: :pending,
      checkout_context: {
        country: @country,
        merchant_category: @merchant_category,
        payment_method: @payment_method,
        channel: @channel
      }
    )

    provider_key, reason, decision = ProviderRouter.new(
      amount_cents: @amount_cents,
      currency: @currency,
      country: @country,
      merchant_category: @merchant_category,
      payment_method: @payment_method,
      channel: @channel
    ).choose
    result = ProviderExecutionClient.new.execute(
      attempt_id: attempt.id,
      provider_key: provider_key,
      amount_cents: @amount_cents,
      currency: @currency,
      country: @country,
      merchant_category: @merchant_category,
      payment_method: @payment_method,
      channel: @channel
    )

    attempt.update!(
      provider_key: provider_key,
      routing_reason: reason,
      routing_decision: decision,
      status: result.fetch(:status),
      provider_reference: result.fetch(:reference),
      latency_ms: result.fetch(:latency_ms),
      fee_cents: result.fetch(:fee_cents),
      outcome_recorded_at: Time.current
    )
    RoutingOutcomeJob.perform_later(attempt.id)
    attempt
  rescue ActiveRecord::RecordNotUnique
    validate_replay!(PaymentAttempt.find_by!(merchant_id: @merchant_id, idempotency_key: @idempotency_key))
  rescue ProviderExecutionError
    attempt&.update!(
      provider_key: provider_key,
      routing_reason: reason,
      routing_decision: decision,
      status: :unknown,
      outcome_recorded_at: Time.current
    )
    attempt
  end

  private

  def validate_replay!(attempt)
    same_request = attempt.amount_cents == @amount_cents &&
      attempt.currency == @currency &&
      attempt.checkout_context.fetch("country", "US") == @country &&
      attempt.checkout_context.fetch("merchant_category", "retail") == @merchant_category &&
      attempt.checkout_context.fetch("payment_method", "card") == @payment_method &&
      attempt.checkout_context.fetch("channel", "web") == @channel
    raise IdempotencyConflictError, "Idempotency-Key was already used with a different checkout request" unless same_request

    attempt
  end
end
