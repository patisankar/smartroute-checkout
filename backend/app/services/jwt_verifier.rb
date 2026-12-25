require "net/http"
require "json"
require "jwt"

# Verifies OAuth 2.0 access tokens (JWT, RS256) issued by the OIDC provider.
# Signature keys come from the provider's JWKS endpoint and are cached; an unknown `kid`
# triggers at most one refresh per MIN_REFRESH_INTERVAL.
class JwtVerifier
  class Invalid < StandardError; end
  class Unavailable < StandardError; end

  CACHE_TTL = 600
  MIN_REFRESH_INTERVAL = 30

  class << self
    attr_writer :default

    def default
      @default ||= new
    end
  end

  def initialize(issuer: ENV["OIDC_ISSUER"], jwks_url: ENV["OIDC_JWKS_URL"], audience: ENV["OIDC_AUDIENCE"], fetcher: nil)
    @issuer = issuer.to_s
    @jwks_url = jwks_url.to_s
    @audience = audience.to_s
    @fetcher = fetcher || method(:http_fetch)
    @mutex = Mutex.new
    @jwks = nil
    @fetched_at = nil
  end

  def verify(token)
    raise Unavailable, "OIDC is not configured" if [@issuer, @jwks_url, @audience].any?(&:empty?)

    payload, = JWT.decode(
      token, nil, true,
      algorithms: ["RS256"], iss: @issuer, verify_iss: true, aud: @audience, verify_aud: true,
      jwks: ->(options) { jwks(force: options[:invalidate]) }
    )
    payload
  rescue JWT::DecodeError => error
    raise Invalid, error.class.name
  end

  private

  def jwks(force: false)
    @mutex.synchronize do
      age = @fetched_at ? Time.now - @fetched_at : Float::INFINITY
      stale = @jwks.nil? || age > CACHE_TTL || (force && age > MIN_REFRESH_INTERVAL)
      if stale
        @jwks = JSON.parse(@fetcher.call(@jwks_url))
        @fetched_at = Time.now
      end
      @jwks
    end
  rescue IOError, SystemCallError, Timeout::Error, JSON::ParserError => error
    raise Unavailable, "could not load signing keys: #{error.class}"
  end

  def http_fetch(url)
    uri = URI(url)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 1, read_timeout: 2) do |http|
      http.get(uri.request_uri)
    end
    raise IOError, "JWKS endpoint returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body
  end
end
