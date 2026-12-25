package com.smartcheckout.execution.mcp;

import org.springaicommunity.mcp.annotation.McpTool;
import org.springaicommunity.mcp.annotation.McpToolParam;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientResponseException;
import org.springframework.web.client.ResourceAccessException;

import java.util.Map;

@Component
public class CheckoutMcpTools {
    private final RestClient rails;

    public CheckoutMcpTools(
            RestClient.Builder builder,
            @Value("${app.rails-api-url}") String railsApiUrl,
            RailsTokenProvider tokens) {
        var requestFactory = new org.springframework.http.client.SimpleClientHttpRequestFactory();
        requestFactory.setConnectTimeout(2_000);
        requestFactory.setReadTimeout(5_000);
        this.rails = builder.baseUrl(railsApiUrl)
                .requestFactory(requestFactory)
                .requestInterceptor((request, body, execution) -> {
                    request.getHeaders().setBearerAuth(tokens.token());
                    return execution.execute(request, body);
                })
                .build();
    }

    @McpTool(name = "list_recent_payment_attempts",
            description = "List recent simulated checkout attempts for the demo merchant.")
    public String listRecentPaymentAttempts() {
        return callRails(() -> rails.get()
                .uri("/api/v1/payment_attempts")
                .retrieve()
                .body(String.class));
    }

    @McpTool(name = "get_payment_attempt",
            description = "Get one simulated payment attempt, including its provider routing decision.")
    public String getPaymentAttempt(
            @McpToolParam(description = "Positive payment attempt ID", required = true) long attemptId) {
        if (attemptId < 1) return "Invalid input: attemptId must be positive.";
        return callRails(() -> rails.get()
                .uri("/api/v1/payment_attempts/{id}", attemptId)
                .retrieve()
                .body(String.class));
    }

    @McpTool(name = "create_simulated_checkout",
            description = "Create a simulated checkout. This never sends a real payment. Reuse the same idempotency key when retrying the same checkout.")
    public String createSimulatedCheckout(
            @McpToolParam(description = "Amount in cents; must be positive", required = true) int amountCents,
            @McpToolParam(description = "ISO currency, for example USD", required = true) String currency,
            @McpToolParam(description = "Supported country code: US, CA, or GB", required = true) String country,
            @McpToolParam(description = "Category: retail, travel, digital_goods, or subscription", required = true) String merchantCategory,
            @McpToolParam(description = "Payment method: card or wallet", required = true) String paymentMethod,
            @McpToolParam(description = "Channel: web or mobile", required = true) String channel,
            @McpToolParam(description = "Stable idempotency key for this checkout; reuse it when retrying", required = true) String idempotencyKey) {
        if (amountCents < 1) return "Invalid input: amountCents must be positive.";
        if (currency == null || currency.isBlank() || country == null || country.isBlank()
                || merchantCategory == null || merchantCategory.isBlank()
                || paymentMethod == null || paymentMethod.isBlank()
                || channel == null || channel.isBlank()) {
            return "Invalid input: currency, country, merchantCategory, paymentMethod, and channel are required.";
        }
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            return "Invalid input: idempotencyKey is required.";
        }

        Map<String, Object> checkout = Map.of(
                "amount_cents", amountCents,
                "currency", currency,
                "country", country,
                "merchant_category", merchantCategory,
                "payment_method", paymentMethod,
                "channel", channel);
        return callRails(() -> rails.post()
                .uri("/api/v1/checkout")
                .header("Idempotency-Key", idempotencyKey)
                .body(Map.of("checkout", checkout))
                .retrieve()
                .body(String.class));
    }

    private String callRails(RailsCall call) {
        try {
            String response = call.execute();
            return response == null ? "Rails API returned an empty response." : response;
        } catch (RestClientResponseException error) {
            return "Rails API returned HTTP " + error.getStatusCode().value() + ": " + error.getResponseBodyAsString();
        } catch (IllegalStateException error) {
            return "Could not authenticate to the Rails API; no result was confirmed.";
        } catch (ResourceAccessException error) {
            return "Rails API is unavailable; no result was confirmed. Retry with the same idempotency key if you submitted a checkout.";
        }
    }

    @FunctionalInterface
    private interface RailsCall {
        String execute();
    }
}
