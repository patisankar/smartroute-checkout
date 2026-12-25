module Api
  module V1
    class PaymentAttemptsController < ApplicationController
      def index
        attempts = PaymentAttempt.order(created_at: :desc).limit(100)
        render json: attempts.map { |attempt|
          {
            id: attempt.id,
            status: attempt.status,
            amount_cents: attempt.amount_cents,
            currency: attempt.currency,
            provider: attempt.provider_key,
            latency_ms: attempt.latency_ms,
            created_at: attempt.created_at
          }
        }
      end

      def show
        attempt = PaymentAttempt.find_by(id: params[:id])
        return render json: { error: "Payment attempt not found" }, status: :not_found unless attempt

        render json: {
          id: attempt.id,
          status: attempt.status,
          amount_cents: attempt.amount_cents,
          currency: attempt.currency,
          provider: attempt.provider_key,
          routing_reason: attempt.routing_reason,
          routing_decision: attempt.routing_decision,
          provider_reference: attempt.provider_reference,
          latency_ms: attempt.latency_ms,
          fee_cents: attempt.fee_cents,
          created_at: attempt.created_at
        }
      end
    end
  end
end
