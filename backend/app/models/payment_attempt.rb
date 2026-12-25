class PaymentAttempt < ApplicationRecord
  enum :status, { pending: "pending", succeeded: "succeeded", declined: "declined", unknown: "unknown" }, default: :pending

  validates :idempotency_key, presence: true, uniqueness: { scope: :merchant_id }
  validates :amount_cents, numericality: { greater_than: 0 }
  validates :currency, presence: true
end
