module Types
  class QueryType < Types::BaseObject
    description "Operations queries. Require a bearer token with role ops or merchant; merchants see only their own attempts."

    field :payment_attempts, Types::PaymentAttemptType.connection_type, null: false,
          description: "Newest first. Cursor-paginated (first/after), at most 100 per page.",
          max_page_size: 100 do
      argument :status, Types::PaymentStatusEnum, required: false
    end

    field :payment_attempt, Types::PaymentAttemptType, null: true do
      argument :id, ID, required: true
    end

    def payment_attempts(status: nil)
      scope = visible_attempts
      scope = scope.where(status: status) if status
      scope.order(created_at: :desc, id: :desc)
    end

    def payment_attempt(id:)
      visible_attempts.find_by(id: id)
    end

    private

    def visible_attempts
      auth = context[:auth]
      unless auth&.authorized?
        code = auth ? "FORBIDDEN" : "UNAUTHENTICATED"
        raise GraphQL::ExecutionError.new(auth ? "forbidden" : "authentication required", extensions: { code: code })
      end

      auth.visible_attempts
    end
  end
end
