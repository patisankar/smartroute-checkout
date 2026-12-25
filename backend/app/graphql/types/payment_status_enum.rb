module Types
  class PaymentStatusEnum < Types::BaseEnum
    graphql_name "PaymentStatus"
    value "PENDING", value: "pending"
    value "SUCCEEDED", value: "succeeded"
    value "DECLINED", value: "declined"
    value "FAILED", value: "failed", description: "Rejected by the provider; terminal, not retried"
    value "UNKNOWN", value: "unknown", description: "Outcome unconfirmed; a replay with the same key re-checks it"
  end
end
