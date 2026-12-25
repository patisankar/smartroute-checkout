package com.smartcheckout.execution.mcp;

import org.junit.jupiter.api.Test;
import org.springframework.web.client.ResourceAccessException;

import java.time.Clock;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class RailsTokenProviderTest {
    private static final class MutableClock extends Clock {
        Instant now = Instant.parse("2026-01-01T00:00:00Z");
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { return this; }
        @Override public Instant instant() { return now; }
    }

    @Test
    void cachesTheTokenAndRefreshesShortlyBeforeExpiry() {
        AtomicInteger calls = new AtomicInteger();
        MutableClock clock = new MutableClock();
        RailsTokenProvider provider = new RailsTokenProvider(
                () -> Map.of("access_token", "token-" + calls.incrementAndGet(), "expires_in", 300), clock);

        assertThat(provider.token()).isEqualTo("token-1");
        clock.now = clock.now.plusSeconds(200);
        assertThat(provider.token()).isEqualTo("token-1");
        clock.now = clock.now.plusSeconds(80); // inside the 30s early-refresh window
        assertThat(provider.token()).isEqualTo("token-2");
        assertThat(calls.get()).isEqualTo(2);
    }

    @Test
    void failsClosedWhenTheTokenEndpointIsUnavailableOrReturnsNoToken() {
        RailsTokenProvider unavailable = new RailsTokenProvider(
                () -> { throw new ResourceAccessException("down"); }, new MutableClock());
        assertThatThrownBy(unavailable::token).isInstanceOf(IllegalStateException.class);

        RailsTokenProvider empty = new RailsTokenProvider(() -> Map.of(), new MutableClock());
        assertThatThrownBy(empty::token).isInstanceOf(IllegalStateException.class);
    }
}
