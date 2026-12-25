class CreatePaymentAttempts < ActiveRecord::Migration[8.0]
  def change
    create_table :payment_attempts do |t|
      t.string :merchant_id, null: false
      t.string :idempotency_key, null: false
      t.integer :amount_cents, null: false
      t.string :currency, null: false, limit: 3
      t.string :status, null: false, default: "pending"
      t.string :provider_key
      t.string :routing_reason
      t.jsonb :routing_decision, null: false, default: {}
      t.string :provider_reference
      t.integer :latency_ms
      t.integer :fee_cents
      t.jsonb :checkout_context, null: false, default: {}
      t.datetime :outcome_recorded_at
      t.timestamps
    end

    add_index :payment_attempts, %i[merchant_id idempotency_key], unique: true
    add_index :payment_attempts, :created_at
    add_index :payment_attempts, %i[provider_key status]
  end
end
