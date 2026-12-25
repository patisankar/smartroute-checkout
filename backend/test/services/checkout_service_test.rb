require "test_helper"

class CheckoutServiceTest < ActiveSupport::TestCase
  RESULT = { status: "succeeded", reference: "sim_northstar_1", latency_ms: 170, fee_cents: 140 }.freeze
  ROUTE = ["northstar", "ml_model", { "scores" => { "northstar" => 0.9 }, "selected_provider_propensity" => 0.9 }].freeze

  def service(key: "key-1", amount: 5000, **overrides)
    CheckoutService.new(
      merchant_id: "demo", idempotency_key: key, amount_cents: amount, currency: "USD", country: "US",
      merchant_category: "retail", payment_method: "card", channel: "web", **overrides
    )
  end

  def with_stubs(execute:, route: ROUTE)
    ProviderRouter.stub_any_instance(:choose, route) do
      ProviderExecutionClient.stub_any_instance(:execute, execute) { yield }
    end
  end

  test "successful checkout persists the routing decision and enqueues the outcome" do
    with_stubs(execute: ->(**) { RESULT }) do
      attempt = service.call
      assert attempt.succeeded?
      assert_equal "northstar", attempt.provider_key
      assert_equal "ml_model", attempt.routing_reason
      assert_enqueued_with(job: RoutingOutcomeJob, args: [attempt.id])
    end
  end

  test "provider is persisted before execution so a timeout leaves a re-drivable attempt" do
    with_stubs(execute: ->(**) { raise ProviderExecutionError, "timeout" }) do
      attempt = service.call
      assert attempt.unknown?
      assert_equal "northstar", attempt.reload.provider_key
      assert_not_nil attempt.routing_decision["scores"]
    end
  end

  test "replaying an unknown attempt re-drives execution with the same provider" do
    calls = []
    with_stubs(execute: ->(**args) { calls << args; calls.size == 1 ? raise(ProviderExecutionError, "timeout") : RESULT }) do
      first = service.call
      assert first.unknown?
      second = service.call
      assert_equal first.id, second.id
      assert second.succeeded?
      assert_equal %w[northstar northstar], calls.map { |c| c[:provider_key] }
      assert_equal 1, PaymentAttempt.count
    end
  end

  test "replaying a final attempt does not call the provider again" do
    count = 0
    with_stubs(execute: ->(**) { count += 1; RESULT }) do
      service.call
      service.call
    end
    assert_equal 1, count
  end

  test "stuck pending attempt is resumed on replay" do
    PaymentAttempt.create!(merchant_id: "demo", idempotency_key: "key-1", amount_cents: 5000, currency: "USD",
                           status: :pending, provider_key: "northstar", routing_reason: "ml_model",
                           checkout_context: { country: "US", merchant_category: "retail", payment_method: "card", channel: "web" })
    with_stubs(execute: ->(**) { RESULT }) do
      assert service.call.succeeded?
    end
  end

  test "a rejected provider request is terminal and not retried" do
    count = 0
    with_stubs(execute: ->(**) { count += 1; raise ProviderRejectedError, "HTTP 422" }) do
      assert service.call.failed?
      assert service.call.failed?
    end
    assert_equal 1, count
    assert_no_enqueued_jobs
  end

  test "same key with a different request conflicts" do
    with_stubs(execute: ->(**) { RESULT }) do
      service.call
      assert_raises(IdempotencyConflictError) { service(amount: 9999).call }
    end
  end

  test "enqueue failure does not fail a recorded payment" do
    with_stubs(execute: ->(**) { RESULT }) do
      RoutingOutcomeJob.stub(:perform_later, ->(*) { raise "redis down" }) do
        assert service.call.succeeded?
      end
    end
  end

  test "input validation" do
    assert_raises(ArgumentError) { service(amount: "12.9") }
    assert_raises(ArgumentError) { service(amount: 0) }
    assert_raises(ArgumentError) { service(amount: 3_000_000_000) }
    assert_raises(ArgumentError) { service(key: "k" * 256) }
    assert_raises(ArgumentError) { service(country: "FR") }
  end
end
