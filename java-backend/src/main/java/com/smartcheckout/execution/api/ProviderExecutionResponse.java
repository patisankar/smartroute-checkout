package com.smartcheckout.execution.api;

public record ProviderExecutionResponse(
        Long paymentAttemptId,
        String providerKey,
        String status,
        String providerReference,
        int latencyMs,
        int feeCents,
        boolean replayed) {
}
