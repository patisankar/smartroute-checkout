module Types
  # Operations view of an attempt; only reachable through role-checked queries.
  class PaymentAttemptType < Types::CheckoutReceiptType
    graphql_name "PaymentAttempt"

    field :latency_ms, Integer, null: true
    field :fee_cents, Integer, null: true
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
  end
end
