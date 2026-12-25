# Who is calling, derived from verified token claims. Shared by REST and GraphQL so both
# apply identical role and merchant-visibility rules.
class AuthContext
  def initialize(claims)
    @claims = claims
  end

  def roles
    Array(@claims.dig("realm_access", "roles"))
  end

  def ops?
    roles.include?("ops")
  end

  def merchant?
    roles.include?("merchant")
  end

  def merchant_id
    @claims["merchant_id"].to_s
  end

  # Ops, or a merchant that carries a merchant_id claim.
  def authorized?
    ops? || (merchant? && merchant_id.present?)
  end

  # Ops sees every merchant; a merchant sees only their own attempts.
  def visible_attempts
    ops? ? PaymentAttempt.all : PaymentAttempt.where(merchant_id: merchant_id)
  end
end
