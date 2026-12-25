module Types
  class CheckoutInputType < GraphQL::Schema::InputObject
    graphql_name "CheckoutInput"

    argument :idempotency_key, String, required: true,
             description: "Reuse the same key when retrying the same checkout; a changed request with a used key conflicts."
    argument :amount_cents, Integer, required: true
    argument :currency, String, required: true, description: "USD, CAD or GBP"
    argument :country, String, required: false, default_value: "US", description: "US, CA or GB"
    argument :merchant_category, String, required: false, default_value: "retail"
    argument :payment_method, String, required: false, default_value: "card"
    argument :channel, String, required: false, default_value: "web"
  end
end
