module Api
  module V1
    # GraphQL entry point. Anonymous requests are allowed (the createCheckout mutation is public,
    # like REST checkout); an invalid or unverifiable token is rejected outright. Queries enforce
    # roles per field through the AuthContext in the execution context.
    class GraphqlController < ApplicationController
      MAX_QUERY_LENGTH = 10_000

      def execute
        query = params[:query].to_s
        return render(json: { error: "query is required" }, status: :bad_request) if query.empty?
        return render(json: { error: "query is too large" }, status: :bad_request) if query.length > MAX_QUERY_LENGTH

        auth = authenticate
        return if performed?

        result = SmartCheckoutSchema.execute(
          query,
          variables: variables,
          operation_name: params[:operationName],
          context: { auth: auth }
        )
        render json: result
      rescue JSON::ParserError, ArgumentError => error
        render json: { error: "invalid request: #{error.message}" }, status: :bad_request
      end

      private

      def authenticate
        token = request.authorization.to_s[/\ABearer (.+)\z/, 1]
        return nil unless token

        AuthContext.new(JwtVerifier.default.verify(token))
      rescue JwtVerifier::Invalid
        render json: { errors: [{ message: "unauthorized", extensions: { code: "UNAUTHENTICATED" } }] }, status: :unauthorized
        nil
      rescue JwtVerifier::Unavailable => error
        Rails.logger.error("authentication unavailable: #{error.message}")
        render json: { errors: [{ message: "authentication unavailable" }] }, status: :service_unavailable
        nil
      end

      def variables
        raw = params[:variables]
        case raw
        when String then raw.empty? ? {} : JSON.parse(raw)
        when ActionController::Parameters then raw.to_unsafe_h
        when nil then {}
        else raise ArgumentError, "variables must be an object"
        end
      end
    end
  end
end
