# Bearer-token (OAuth 2.0 access token) authentication for non-public REST endpoints.
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :authenticate!
  end

  private

  def authenticate!
    token = bearer_token
    return render(json: { error: "unauthorized" }, status: :unauthorized) unless token

    @auth = AuthContext.new(JwtVerifier.default.verify(token))
    render json: { error: "forbidden" }, status: :forbidden unless @auth.authorized?
  rescue JwtVerifier::Invalid
    render json: { error: "unauthorized" }, status: :unauthorized
  rescue JwtVerifier::Unavailable => error
    Rails.logger.error("authentication unavailable: #{error.message}")
    render json: { error: "authentication unavailable" }, status: :service_unavailable
  end

  def bearer_token
    request.authorization.to_s[/\ABearer (.+)\z/, 1]
  end

  def visible_attempts
    @auth.visible_attempts
  end
end
