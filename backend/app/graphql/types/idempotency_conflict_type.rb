module Types
  class IdempotencyConflictType < Types::BaseObject
    graphql_name "IdempotencyConflict"
    description "The idempotency key was already used with a different checkout request."
    field :message, String, null: false
  end
end
