module Mutations
  # Delegates to CheckoutService so replay, resume and conflict behavior match REST exactly.
  # Expected failures are typed members of the result union, not top-level GraphQL errors.
  class CreateCheckout < GraphQL::Schema::Mutation
    description "Create a simulated checkout. Public, like POST /api/v1/checkout. No real payment is made."
    argument :input, Types::CheckoutInputType, required: true
    type Types::CheckoutResultUnion, null: false

    def resolve(input:)
      CheckoutService.new(
        merchant_id: "demo",
        idempotency_key: input[:idempotency_key],
        amount_cents: input[:amount_cents],
        currency: input[:currency],
        country: input[:country],
        merchant_category: input[:merchant_category],
        payment_method: input[:payment_method],
        channel: input[:channel]
      ).call
    rescue IdempotencyConflictError => error
      Types::IdempotencyConflict.new(error.message)
    rescue ArgumentError, ActiveRecord::RecordInvalid => error
      Types::InvalidCheckout.new(error.message)
    end
  end
end
