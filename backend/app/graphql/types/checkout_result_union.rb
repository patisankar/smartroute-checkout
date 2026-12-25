module Types
  class CheckoutResultUnion < GraphQL::Schema::Union
    graphql_name "CheckoutResult"
    possible_types Types::CheckoutReceiptType, Types::IdempotencyConflictType, Types::InvalidCheckoutType

    def self.resolve_type(object, _context)
      case object
      when Types::IdempotencyConflict then Types::IdempotencyConflictType
      when Types::InvalidCheckout then Types::InvalidCheckoutType
      else Types::CheckoutReceiptType
      end
    end
  end
end
