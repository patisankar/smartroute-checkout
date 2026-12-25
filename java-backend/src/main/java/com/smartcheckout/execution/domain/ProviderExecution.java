package com.smartcheckout.execution.domain;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import jakarta.persistence.UniqueConstraint;

import java.time.Instant;

@Entity
@Table(name = "provider_executions", uniqueConstraints = {
        @UniqueConstraint(name = "uk_provider_execution_attempt", columnNames = "payment_attempt_id")
})
public class ProviderExecution {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "payment_attempt_id", nullable = false, updatable = false)
    private Long paymentAttemptId;

    @Column(name = "provider_key", nullable = false, updatable = false)
    private String providerKey;

    @Column(nullable = false, updatable = false)
    private String status;

    @Column(name = "provider_reference", nullable = false, updatable = false)
    private String providerReference;

    @Column(name = "latency_ms", nullable = false, updatable = false)
    private int latencyMs;

    @Column(name = "fee_cents", nullable = false, updatable = false)
    private int feeCents;

    @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    protected ProviderExecution() {
    }

    public ProviderExecution(Long paymentAttemptId, String providerKey, String status,
                             String providerReference, int latencyMs, int feeCents) {
        this.paymentAttemptId = paymentAttemptId;
        this.providerKey = providerKey;
        this.status = status;
        this.providerReference = providerReference;
        this.latencyMs = latencyMs;
        this.feeCents = feeCents;
        this.createdAt = Instant.now();
    }

    public Long getPaymentAttemptId() { return paymentAttemptId; }
    public String getProviderKey() { return providerKey; }
    public String getStatus() { return status; }
    public String getProviderReference() { return providerReference; }
    public int getLatencyMs() { return latencyMs; }
    public int getFeeCents() { return feeCents; }
}
