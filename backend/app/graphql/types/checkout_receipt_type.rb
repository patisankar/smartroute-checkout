module Types
  # What a shopper gets back from createCheckout. Same fields as the public REST checkout response.
  class CheckoutReceiptType < Types::BaseObject
    graphql_name "CheckoutReceipt"

    field :id, ID, null: false
    field :status, Types::PaymentStatusEnum, null: false
    field :amount_cents, Integer, null: false
    field :currency, String, null: false
    field :provider, String, null: true
    field :routing_reason, String, null: true
    field :routing_decision, GraphQL::Types::JSON, null: false
    field :provider_reference, String, null: true

    def provider
      object.provider_key
    end
  end
end
