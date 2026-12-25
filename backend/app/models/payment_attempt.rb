class PaymentAttempt < ApplicationRecord
  enum :status, { pending: "pending", succeeded: "succeeded", declined: "declined", failed: "failed", unknown: "unknown" }, default: :pending

  # Uniqueness is enforced by the (merchant_id, idempotency_key) DB index; a validation
  # would turn a legitimate concurrent replay into a 422 instead of a replay.
  validates :idempotency_key, presence: true, length: { maximum: 255 }
  validates :amount_cents, numericality: { greater_than: 0 }
  validates :currency, presence: true
end
