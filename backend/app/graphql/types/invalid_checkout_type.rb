module Types
  class InvalidCheckoutType < Types::BaseObject
    graphql_name "InvalidCheckout"
    description "The checkout request failed validation."
    field :message, String, null: false
  end
end
