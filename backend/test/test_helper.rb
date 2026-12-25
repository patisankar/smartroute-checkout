ENV["RAILS_ENV"] = "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"

ActiveJob::Base.queue_adapter = :test

class ActiveSupport::TestCase
  setup { PaymentAttempt.delete_all }
end

require "openssl"
require "jwt"

# Signs test tokens with a throwaway RSA key and points JwtVerifier at the matching JWKS.
module JwtTestHelper
  ISSUER = "http://idp.test/realms/smartroute".freeze
  AUDIENCE = "smartroute-api".freeze

  def install_test_verifier
    @key = OpenSSL::PKey::RSA.generate(2048)
    jwk = JWT::JWK.new(@key, kid: "test-key").export
    JwtVerifier.default = JwtVerifier.new(
      issuer: ISSUER, jwks_url: "http://idp.test/certs", audience: AUDIENCE,
      fetcher: ->(_url) { JSON.generate(keys: [jwk]) }
    )
  end

  def token(roles: ["ops"], merchant_id: nil, iss: ISSUER, aud: AUDIENCE, exp: 5.minutes.from_now.to_i, key: @key)
    claims = { iss: iss, aud: aud, exp: exp, realm_access: { roles: roles } }
    claims[:merchant_id] = merchant_id if merchant_id
    JWT.encode(claims, key, "RS256", kid: "test-key")
  end

  def auth(**opts)
    { "Authorization" => "Bearer #{token(**opts)}" }
  end
end

# Minimal stub_any_instance (no mocha dependency): replaces an instance method for the block.
class Object
  def self.stub_any_instance(name, value_or_proc)
    original = instance_method(name)
    define_method(name) { |*args, **kwargs| value_or_proc.respond_to?(:call) ? value_or_proc.call(**kwargs) : value_or_proc }
    yield
  ensure
    define_method(name, original)
  end
end
