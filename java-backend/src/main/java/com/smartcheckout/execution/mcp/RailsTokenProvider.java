package com.smartcheckout.execution.mcp;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.util.LinkedMultiValueMap;
import org.springframework.util.MultiValueMap;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestClientException;

import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.function.Supplier;

/** OAuth 2.0 client-credentials token for calling Rails; cached until shortly before expiry. */
@Component
public class RailsTokenProvider {
    private static final Duration EARLY_REFRESH = Duration.ofSeconds(30);

    private final Supplier<Map<String, Object>> tokenEndpoint;
    private final java.time.Clock clock;
    private String accessToken;
    private Instant expiresAt = Instant.EPOCH;

    @org.springframework.beans.factory.annotation.Autowired
    public RailsTokenProvider(
            RestClient.Builder builder,
            @Value("${app.oauth.token-url}") String tokenUrl,
            @Value("${app.oauth.client-id}") String clientId,
            @Value("${app.oauth.client-secret}") String clientSecret) {
        this(() -> requestToken(builder, tokenUrl, clientId, clientSecret), java.time.Clock.systemUTC());
    }

    RailsTokenProvider(Supplier<Map<String, Object>> tokenEndpoint, java.time.Clock clock) {
        this.tokenEndpoint = tokenEndpoint;
        this.clock = clock;
    }

    public synchronized String token() {
        if (accessToken == null || clock.instant().isAfter(expiresAt.minus(EARLY_REFRESH))) {
            refresh();
        }
        return accessToken;
    }

    private void refresh() {
        try {
            Map<String, Object> body = tokenEndpoint.get();
            Object token = body == null ? null : body.get("access_token");
            if (!(token instanceof String value) || value.isBlank()) {
                throw new IllegalStateException("Token endpoint returned no access_token");
            }
            long seconds = body.get("expires_in") instanceof Number n ? n.longValue() : 60;
            accessToken = value;
            expiresAt = clock.instant().plusSeconds(seconds);
        } catch (RestClientException error) {
            accessToken = null;
            throw new IllegalStateException("Could not obtain an access token for Rails", error);
        }
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> requestToken(RestClient.Builder builder, String url, String id, String secret) {
        MultiValueMap<String, String> form = new LinkedMultiValueMap<>();
        form.add("grant_type", "client_credentials");
        form.add("client_id", id);
        form.add("client_secret", secret);
        var factory = new org.springframework.http.client.SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(2_000);
        factory.setReadTimeout(5_000);
        return builder.clone().requestFactory(factory).build().post()
                .uri(url)
                .contentType(MediaType.APPLICATION_FORM_URLENCODED)
                .body(form)
                .retrieve()
                .body(Map.class);
    }
}
