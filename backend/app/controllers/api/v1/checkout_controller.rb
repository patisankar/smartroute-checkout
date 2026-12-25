module Api
  module V1
    class CheckoutController < ApplicationController
      def create
        key = request.headers["Idempotency-Key"].presence
        return render json: { error: "Idempotency-Key header is required" }, status: :bad_request unless key

        attempt = CheckoutService.new(
          merchant_id: "demo",
          idempotency_key: key,
          amount_cents: checkout_params.fetch(:amount_cents),
          currency: checkout_params.fetch(:currency),
          country: checkout_params.fetch(:country, "US"),
          merchant_category: checkout_params.fetch(:merchant_category, "retail"),
          payment_method: checkout_params.fetch(:payment_method, "card"),
          channel: checkout_params.fetch(:channel, "web")
        ).call

        render json: attempt_payload(attempt), status: attempt.pending? ? :accepted : :ok
      rescue IdempotencyConflictError => error
        render json: { error: error.message }, status: :conflict
      rescue ActiveRecord::RecordInvalid => error
        render json: { error: error.record.errors.full_messages.join(", ") }, status: :unprocessable_entity
      rescue ArgumentError => error
        render json: { error: error.message }, status: :unprocessable_entity
      end

      private

      def checkout_params
        params.require(:checkout).permit(:amount_cents, :currency, :country, :merchant_category, :payment_method, :channel)
      end

      def attempt_payload(attempt)
        {
          id: attempt.id,
          status: attempt.status,
          amount_cents: attempt.amount_cents,
          currency: attempt.currency,
          provider: attempt.provider_key,
          routing_reason: attempt.routing_reason,
          routing_decision: attempt.routing_decision,
          provider_reference: attempt.provider_reference
        }
      end
    end
  end
end
