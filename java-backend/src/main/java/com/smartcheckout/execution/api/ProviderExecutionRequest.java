package com.smartcheckout.execution.api;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;

public record ProviderExecutionRequest(
        @NotNull @Min(1) Long paymentAttemptId,
        @NotBlank String providerKey,
        @NotNull @Min(1) Integer amountCents,
        @NotBlank String currency,
        @NotBlank String country,
        @NotBlank String merchantCategory,
        @NotBlank String paymentMethod,
        @NotBlank String channel) {
}
