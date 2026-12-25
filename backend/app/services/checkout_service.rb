class IdempotencyConflictError < StandardError; end

class CheckoutService
  COUNTRIES = %w[US CA GB].freeze
  CURRENCIES = %w[USD CAD GBP].freeze
  MERCHANT_CATEGORIES = %w[retail travel digital_goods subscription].freeze
  PAYMENT_METHODS = %w[card wallet].freeze
  CHANNELS = %w[web mobile].freeze
  MAX_AMOUNT_CENTS = 100_000_000
  MAX_KEY_LENGTH = 255

  def initialize(merchant_id:, idempotency_key:, amount_cents:, currency:, country:, merchant_category:, payment_method:, channel:)
    @merchant_id = merchant_id
    @idempotency_key = idempotency_key.to_s
    @amount_cents = parse_amount(amount_cents)
    @currency = currency.to_s.upcase
    @country = country.to_s.upcase
    @merchant_category = merchant_category.to_s.downcase
    @payment_method = payment_method.to_s.downcase
    @channel = channel.to_s.downcase
    raise ArgumentError, "Idempotency-Key is too long" if @idempotency_key.length > MAX_KEY_LENGTH
    raise ArgumentError, "Unsupported country" unless COUNTRIES.include?(@country)
    raise ArgumentError, "Unsupported currency" unless CURRENCIES.include?(@currency)
    raise ArgumentError, "Unsupported merchant category" unless MERCHANT_CATEGORIES.include?(@merchant_category)
    raise ArgumentError, "Unsupported payment method" unless PAYMENT_METHODS.include?(@payment_method)
    raise ArgumentError, "Unsupported checkout channel" unless CHANNELS.include?(@channel)
  end

  def call
    existing = find_attempt
    return resume(validate_replay!(existing)) if existing

    execute(create_attempt!)
  rescue ActiveRecord::RecordNotUnique
    resume(validate_replay!(find_attempt!))
  end

  private

  def find_attempt
    PaymentAttempt.find_by(merchant_id: @merchant_id, idempotency_key: @idempotency_key)
  end

  def find_attempt!
    PaymentAttempt.find_by!(merchant_id: @merchant_id, idempotency_key: @idempotency_key)
  end

  # The routing decision is persisted before any provider call, so a retry after a
  # crash or timeout re-uses the same provider (Java rejects a different one).
  def create_attempt!
    provider_key, reason, decision = ProviderRouter.new(
      amount_cents: @amount_cents,
      currency: @currency,
      country: @country,
      merchant_category: @merchant_category,
      payment_method: @payment_method,
      channel: @channel
    ).choose

    PaymentAttempt.create!(
      merchant_id: @merchant_id,
      idempotency_key: @idempotency_key,
      amount_cents: @amount_cents,
      currency: @currency,
      status: :pending,
      provider_key: provider_key,
      routing_reason: reason,
      routing_decision: decision,
      checkout_context: {
        country: @country,
        merchant_category: @merchant_category,
        payment_method: @payment_method,
        channel: @channel
      }
    )
  end

  # Pending/unknown attempts are re-driven; the Java execution is idempotent per attempt id.
  def resume(attempt)
    return attempt unless attempt.pending? || attempt.unknown?
    return attempt if attempt.provider_key.blank?

    execute(attempt)
  end

  def execute(attempt)
    result = ProviderExecutionClient.new.execute(
      attempt_id: attempt.id,
      provider_key: attempt.provider_key,
      amount_cents: attempt.amount_cents,
      currency: attempt.currency,
      country: @country,
      merchant_category: @merchant_category,
      payment_method: @payment_method,
      channel: @channel
    )

    attempt.update!(
      status: result.fetch(:status),
      provider_reference: result.fetch(:reference),
      latency_ms: result.fetch(:latency_ms),
      fee_cents: result.fetch(:fee_cents),
      outcome_recorded_at: Time.current
    )
    enqueue_outcome(attempt)
    attempt
  rescue ProviderRejectedError => error
    Rails.logger.error("provider execution rejected attempt=#{attempt.id}: #{error.message}")
    attempt.update!(status: :failed, outcome_recorded_at: Time.current)
    attempt
  rescue ProviderExecutionError => error
    Rails.logger.warn("provider execution unresolved attempt=#{attempt.id}: #{error.message}")
    attempt.update!(status: :unknown, outcome_recorded_at: Time.current) unless attempt.unknown?
    attempt
  end

  def enqueue_outcome(attempt)
    RoutingOutcomeJob.perform_later(attempt.id)
  rescue StandardError => error
    # The payment result is already committed; losing a learning signal must not fail the request.
    Rails.logger.error("could not enqueue routing outcome attempt=#{attempt.id}: #{error.class}")
  end

  def parse_amount(value)
    amount = Integer(value.to_s, 10)
    raise ArgumentError, "amount_cents must be between 1 and #{MAX_AMOUNT_CENTS}" unless amount.between?(1, MAX_AMOUNT_CENTS)

    amount
  rescue ArgumentError, TypeError
    raise ArgumentError, "amount_cents must be a whole number between 1 and #{MAX_AMOUNT_CENTS}"
  end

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
