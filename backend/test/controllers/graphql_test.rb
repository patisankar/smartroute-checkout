require "test_helper"

class GraphqlTest < ActionDispatch::IntegrationTest
  include JwtTestHelper

  RESULT = { status: "succeeded", reference: "sim_northstar_1", latency_ms: 170, fee_cents: 140 }.freeze
  ROUTE = ["northstar", "ml_model", { "scores" => { "northstar" => 0.9 }, "selected_provider_propensity" => 0.9 }].freeze

  LIST = "query($first: Int, $after: String, $status: PaymentStatus) { paymentAttempts(first: $first, after: $after, status: $status) { nodes { id status feeCents } pageInfo { hasNextPage endCursor } } }".freeze
  CHECKOUT = <<~GQL.freeze
    mutation($input: CheckoutInput!) {
      createCheckout(input: $input) {
        __typename
        ... on CheckoutReceipt { id status provider }
        ... on IdempotencyConflict { message }
        ... on InvalidCheckout { message }
      }
    }
  GQL

  setup do
    install_test_verifier
    @demo = Array.new(3) { |i| PaymentAttempt.create!(merchant_id: "demo", idempotency_key: "d#{i}", amount_cents: 100, currency: "USD") }
    @other = PaymentAttempt.create!(merchant_id: "other", idempotency_key: "o1", amount_cents: 200, currency: "USD", status: :declined)
  end

  teardown { JwtVerifier.default = nil }

  def gql(query, variables: {}, headers: {})
    post "/api/v1/graphql", params: { query: query, variables: variables }, headers: headers, as: :json
    JSON.parse(response.body)
  end

  test "queries require authentication, with a typed error code" do
    body = gql(LIST)
    assert_equal "UNAUTHENTICATED", body["errors"].first["extensions"]["code"]
  end

  test "an invalid token is rejected with 401 even for public operations" do
    gql(CHECKOUT, variables: { input: { idempotencyKey: "k", amountCents: 100, currency: "USD" } },
                  headers: { "Authorization" => "Bearer garbage" })
    assert_response :unauthorized
  end

  test "a valid token without a usable role is forbidden" do
    body = gql(LIST, headers: auth(roles: []))
    assert_equal "FORBIDDEN", body["errors"].first["extensions"]["code"]
  end

  test "ops sees all merchants and can filter by status" do
    body = gql(LIST, variables: { first: 10 }, headers: auth(roles: ["ops"]))
    assert_equal 4, body.dig("data", "paymentAttempts", "nodes").size
    body = gql(LIST, variables: { first: 10, status: "DECLINED" }, headers: auth(roles: ["ops"]))
    assert_equal [@other.id.to_s], body.dig("data", "paymentAttempts", "nodes").map { |n| n["id"] }
  end

  test "merchant sees only their own attempts" do
    headers = auth(roles: ["merchant"], merchant_id: "demo")
    body = gql(LIST, variables: { first: 10 }, headers: headers)
    assert_equal @demo.map { |a| a.id.to_s }.sort, body.dig("data", "paymentAttempts", "nodes").map { |n| n["id"] }.sort
    body = gql("query { paymentAttempt(id: \"#{@other.id}\") { id } }", headers: headers)
    assert_nil body.dig("data", "paymentAttempt")
  end

  test "pagination is cursor based and capped" do
    headers = auth(roles: ["ops"])
    first = gql(LIST, variables: { first: 2 }, headers: headers).dig("data", "paymentAttempts")
    assert_equal 2, first["nodes"].size
    assert first["pageInfo"]["hasNextPage"]
    second = gql(LIST, variables: { first: 2, after: first["pageInfo"]["endCursor"] }, headers: headers).dig("data", "paymentAttempts")
    assert_equal 2, second["nodes"].size
    assert_empty first["nodes"].map { |n| n["id"] } & second["nodes"].map { |n| n["id"] }
    capped = gql(LIST, variables: { first: 1000 }, headers: headers).dig("data", "paymentAttempts", "nodes")
    assert_operator capped.size, :<=, 100
  end

  test "createCheckout is public, idempotent, and returns typed errors" do
    ProviderRouter.stub_any_instance(:choose, ROUTE) do
      ProviderExecutionClient.stub_any_instance(:execute, ->(**) { RESULT }) do
        input = { idempotencyKey: "gql-1", amountCents: 5000, currency: "USD" }
        first = gql(CHECKOUT, variables: { input: input }).dig("data", "createCheckout")
        replay = gql(CHECKOUT, variables: { input: input }).dig("data", "createCheckout")
        assert_equal "CheckoutReceipt", first["__typename"]
        assert_equal "SUCCEEDED", first["status"]
        assert_equal first["id"], replay["id"]

        conflict = gql(CHECKOUT, variables: { input: input.merge(amountCents: 9999) }).dig("data", "createCheckout")
        assert_equal "IdempotencyConflict", conflict["__typename"]

        invalid = gql(CHECKOUT, variables: { input: input.merge(idempotencyKey: "gql-2", currency: "EUR") }).dig("data", "createCheckout")
        assert_equal "InvalidCheckout", invalid["__typename"]
      end
    end
  end

  test "the public receipt does not expose ops-only fields" do
    body = gql("mutation { createCheckout(input: {idempotencyKey: \"k\", amountCents: 1, currency: \"USD\"}) { ... on CheckoutReceipt { feeCents } } }")
    assert_match(/doesn't exist on type 'CheckoutReceipt'/, body["errors"].first["message"])
  end

  test "queries deeper than the limit are rejected" do
    deep = "{ __schema { types { fields { type { ofType { ofType { ofType { ofType { name } } } } } } } } }"
    assert_match(/exceeds max depth/, gql(deep)["errors"].first["message"])
  end

  test "oversized or empty requests are bad requests" do
    post "/api/v1/graphql", params: { query: "" }, as: :json
    assert_response :bad_request
    post "/api/v1/graphql", params: { query: "{ #{'a' * 11_000} }" }, as: :json
    assert_response :bad_request
  end
end
