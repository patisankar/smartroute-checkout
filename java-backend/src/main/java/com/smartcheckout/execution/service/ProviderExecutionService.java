package com.smartcheckout.execution.service;

import com.smartcheckout.execution.api.ProviderExecutionRequest;
import com.smartcheckout.execution.api.ProviderExecutionResponse;
import com.smartcheckout.execution.domain.ProviderExecution;
import com.smartcheckout.execution.domain.ProviderExecutionRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.List;
import java.util.Map;

@Service
public class ProviderExecutionService {
    private final ProviderExecutionRepository repository;
    private final List<ProviderProfile> providers = List.of(
            new ProviderProfile("northstar", 0.92, 280, 170,
                    Map.of("US", 0.02, "CA", -0.02, "GB", -0.03),
                    Map.of("retail", 0.03, "travel", 0.01, "digital_goods", -0.02, "subscription", -0.04),
                    Map.of("card", 0.01, "wallet", -0.01), Map.of("web", 0.01, "mobile", -0.01), 0.08),
            new ProviderProfile("bluebank", 0.88, 240, 240,
                    Map.of("US", -0.02, "CA", 0.04, "GB", 0.03),
                    Map.of("retail", -0.02, "travel", -0.03, "digital_goods", 0.05, "subscription", 0.06),
                    Map.of("card", -0.01, "wallet", 0.03), Map.of("web", 0.0, "mobile", 0.02), 0.02));

    public ProviderExecutionService(ProviderExecutionRepository repository) {
        this.repository = repository;
    }

    @Transactional
    public ProviderExecutionResponse execute(ProviderExecutionRequest request) {
        var existing = repository.findByPaymentAttemptId(request.paymentAttemptId());
        if (existing.isPresent()) {
            ProviderExecution saved = existing.get();
            if (!saved.getProviderKey().equals(request.providerKey())) {
                throw new IdempotencyConflictException("Payment attempt already executed with another provider");
            }
            return response(saved, true);
        }

        ProviderProfile profile = providers.stream()
                .filter(candidate -> candidate.key().equals(request.providerKey()))
                .findFirst()
                .orElseThrow(() -> new UnknownProviderException(request.providerKey()));
        double probability = profile.successProbability(request);
        String status = score(request.paymentAttemptId(), profile.key()) < probability ? "succeeded" : "declined";
        String reference = "sim_" + profile.key() + "_" + request.paymentAttemptId();
        int feeCents = (int) Math.round(request.amountCents() * profile.feeBasisPoints() / 10_000.0);
        ProviderExecution execution = new ProviderExecution(request.paymentAttemptId(), profile.key(), status,
                reference, profile.latencyMs(), feeCents);
        return response(repository.saveAndFlush(execution), false);
    }

    private ProviderExecutionResponse response(ProviderExecution execution, boolean replayed) {
        return new ProviderExecutionResponse(execution.getPaymentAttemptId(), execution.getProviderKey(),
                execution.getStatus(), execution.getProviderReference(), execution.getLatencyMs(),
                execution.getFeeCents(), replayed);
    }

    private double score(long attemptId, String providerKey) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest((attemptId + ":" + providerKey).getBytes(StandardCharsets.UTF_8));
            long firstFourBytes = ((long) (digest[0] & 0xff) << 24)
                    | ((long) (digest[1] & 0xff) << 16)
                    | ((long) (digest[2] & 0xff) << 8)
                    | (digest[3] & 0xffL);
            return firstFourBytes / (double) 0xffff_ffffL;
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException("SHA-256 is not available", impossible);
        }
    }

    private record ProviderProfile(String key, double baseSuccess, int feeBasisPoints, int latencyMs,
                                   Map<String, Double> countryBonus, Map<String, Double> merchantBonus,
                                   Map<String, Double> paymentBonus, Map<String, Double> channelBonus,
                                   double highAmountPenalty) {
        double successProbability(ProviderExecutionRequest request) {
            double probability = baseSuccess
                    + countryBonus.getOrDefault(request.country().toUpperCase(), 0.0)
                    + merchantBonus.getOrDefault(request.merchantCategory().toLowerCase(), 0.0)
                    + paymentBonus.getOrDefault(request.paymentMethod().toLowerCase(), 0.0)
                    + channelBonus.getOrDefault(request.channel().toLowerCase(), 0.0);
            if (request.amountCents() > 100_000) probability -= highAmountPenalty;
            return Math.max(0.0, Math.min(1.0, probability));
        }
    }
}
