module Types
  class MutationType < Types::BaseObject
    field :create_checkout, mutation: Mutations::CreateCheckout
  end
end
