package com.smartcheckout.execution.domain;

import org.springframework.data.jpa.repository.JpaRepository;

import java.util.Optional;

public interface ProviderExecutionRepository extends JpaRepository<ProviderExecution, Long> {
    Optional<ProviderExecution> findByPaymentAttemptId(Long paymentAttemptId);
}
