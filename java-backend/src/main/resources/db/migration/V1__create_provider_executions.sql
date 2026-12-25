CREATE TABLE provider_executions (
    id BIGSERIAL PRIMARY KEY,
    payment_attempt_id BIGINT NOT NULL,
    provider_key VARCHAR(64) NOT NULL,
    status VARCHAR(32) NOT NULL,
    provider_reference VARCHAR(128) NOT NULL,
    latency_ms INTEGER NOT NULL,
    fee_cents INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    CONSTRAINT uk_provider_execution_attempt UNIQUE (payment_attempt_id)
);

CREATE INDEX idx_provider_executions_provider_created
    ON provider_executions (provider_key, created_at);
