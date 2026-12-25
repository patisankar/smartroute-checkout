require "test_helper"
require "openssl"
require "json"
require "jwt"

class ApiTest < ActionDispatch::IntegrationTest
  include JwtTestHelper

  setup do
    install_test_verifier
    @demo = PaymentAttempt.create!(merchant_id: "demo", idempotency_key: "k1", amount_cents: 100, currency: "USD")
    @other = PaymentAttempt.create!(merchant_id: "other", idempotency_key: "k2", amount_cents: 200, currency: "USD")
  end

  teardown { JwtVerifier.default = nil }

  test "attempt endpoints require a valid bearer token" do
    get "/api/v1/payment_attempts"
    assert_response :unauthorized
    get "/api/v1/payment_attempts", headers: { "Authorization" => "Bearer garbage" }
    assert_response :unauthorized
  end

  test "rejects wrong issuer, wrong audience, expired token and foreign signing key" do
    [{ iss: "http://evil/realms/x" }, { aud: "other-api" }, { exp: 1.minute.ago.to_i },
     { key: OpenSSL::PKey::RSA.generate(2048) }].each do |bad|
      get "/api/v1/payment_attempts", headers: auth(**bad)
      assert_response :unauthorized, "expected 401 for #{bad.keys}"
    end
  end

  test "ops sees every merchant" do
    get "/api/v1/payment_attempts", headers: auth(roles: ["ops"])
    assert_response :success
    assert_equal [@demo.id, @other.id].sort, JSON.parse(response.body).map { |a| a["id"] }.sort
  end

  test "merchant sees only their own attempts" do
    get "/api/v1/payment_attempts", headers: auth(roles: ["merchant"], merchant_id: "demo")
    assert_equal [@demo.id], JSON.parse(response.body).map { |a| a["id"] }
    get "/api/v1/payment_attempts/#{@other.id}", headers: auth(roles: ["merchant"], merchant_id: "demo")
    assert_response :not_found
    get "/api/v1/payment_attempts/#{@demo.id}", headers: auth(roles: ["merchant"], merchant_id: "demo")
    assert_response :success
  end

  test "valid token without a usable role is forbidden" do
    get "/api/v1/payment_attempts", headers: auth(roles: [])
    assert_response :forbidden
    get "/api/v1/payment_attempts", headers: auth(roles: ["merchant"]) # no merchant_id claim
    assert_response :forbidden
  end

  test "authentication fails with 503 when OIDC is not configured" do
    JwtVerifier.default = JwtVerifier.new(issuer: "", jwks_url: "", audience: "")
    get "/api/v1/payment_attempts", headers: { "Authorization" => "Bearer #{token}" }
    assert_response :service_unavailable
  end

  test "checkout stays public and requires an idempotency key and valid input" do
    post "/api/v1/checkout", params: { checkout: { amount_cents: 100, currency: "USD" } }, as: :json
    assert_response :bad_request
    post "/api/v1/checkout", headers: { "Idempotency-Key" => "abc" },
         params: { checkout: { amount_cents: "1e3", currency: "USD" } }, as: :json
    assert_response :unprocessable_entity
  end

  test "health is public" do
    get "/health"
    assert_response :success
  end
end
