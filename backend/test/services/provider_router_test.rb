require "test_helper"

class ProviderRouterTest < ActiveSupport::TestCase
  def router(amount: 5000)
    ProviderRouter.new(amount_cents: amount, currency: "USD", country: "US", merchant_category: "retail",
                       payment_method: "card", channel: "web")
  end

  test "falls back to rules when scoring is unavailable" do
    r = router
    r.stub(:score_with_model, nil) do
      provider, reason, decision = r.choose
      assert_equal "northstar", provider
      assert_equal "rules_fallback", reason
      assert_equal 1.0, decision[:selected_provider_propensity]
    end
    r = router(amount: 60_000)
    r.stub(:score_with_model, nil) { assert_equal "bluebank", r.choose.first }
  end

  test "logged propensity matches the actual exploration policy" do
    scores = { "scores" => { "northstar" => 0.9, "bluebank" => 0.8 }, "model_version" => "v" }
    r = router
    r.stub(:score_with_model, scores) do
      SecureRandom.stub(:random_number, 0.5) do
        provider, reason, decision = r.choose
        assert_equal ["northstar", "ml_model"], [provider, reason]
        assert_in_delta 0.90, decision[:selected_provider_propensity]
      end
      SecureRandom.stub(:random_number, 0.01) do
        provider, reason, decision = r.choose
        assert_equal ["bluebank", "simulated_exploration"], [provider, reason]
        assert_in_delta 0.10, decision[:selected_provider_propensity]
      end
    end
  end
end
