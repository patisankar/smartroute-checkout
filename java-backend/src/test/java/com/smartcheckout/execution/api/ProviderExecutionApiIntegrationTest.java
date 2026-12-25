package com.smartcheckout.execution.api;

import com.smartcheckout.execution.domain.ProviderExecutionRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.http.HttpEntity;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import static org.assertj.core.api.Assertions.assertThat;

@Testcontainers(disabledWithoutDocker = true)
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
class ProviderExecutionApiIntegrationTest {
    private static final String SERVICE_TOKEN = "integration-test-token";
    private static final String MCP_SERVICE_TOKEN = "integration-mcp-token";

    @Container
    private static final PostgreSQLContainer<?> POSTGRES = new PostgreSQLContainer<>("postgres:16-alpine")
            .withDatabaseName("smart_checkout_test")
            .withUsername("checkout_test")
            .withPassword("checkout_test");

    @LocalServerPort
    private int port;

    @Autowired
    private TestRestTemplate http;

    @Autowired
    private ProviderExecutionRepository repository;

    @DynamicPropertySource
    static void configureDatabase(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", POSTGRES::getJdbcUrl);
        registry.add("spring.datasource.username", POSTGRES::getUsername);
        registry.add("spring.datasource.password", POSTGRES::getPassword);
        registry.add("app.service-token", () -> SERVICE_TOKEN);
        registry.add("app.mcp-service-token", () -> MCP_SERVICE_TOKEN);
    }

    @BeforeEach
    void clearExecutions() {
        repository.deleteAll();
    }

    @Test
    void executesAndPersistsProviderResultThenReplaysItIdempotently() {
        ProviderExecutionRequest request = request("northstar");

        var first = http.postForEntity(endpoint(), authorized(request), ProviderExecutionResponse.class);
        var replay = http.postForEntity(endpoint(), authorized(request), ProviderExecutionResponse.class);

        assertThat(first.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(first.getBody()).isNotNull();
        assertThat(first.getBody().replayed()).isFalse();
        assertThat(first.getBody().status()).isIn("succeeded", "declined");
        assertThat(replay.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(replay.getBody()).isNotNull();
        assertThat(replay.getBody().replayed()).isTrue();
        assertThat(replay.getBody().providerReference()).isEqualTo(first.getBody().providerReference());
        assertThat(repository.count()).isEqualTo(1);
    }

    @Test
    void rejectsCallsWithoutTheInternalServiceToken() {
        var response = http.postForEntity(endpoint(), new HttpEntity<>(request("northstar")), String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);
        assertThat(repository.count()).isZero();
    }

    @Test
    void protectsTheMcpEndpointWithItsOwnServiceToken() {
        var response = http.postForEntity("http://localhost:" + port + "/mcp", "{}", String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);
    }

    @Test
    void rejectsAnUnsupportedProviderWithoutPersistingAnExecution() {
        var response = http.postForEntity(endpoint(), authorized(request("unknown-provider")), String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.UNPROCESSABLE_ENTITY);
        assertThat(repository.count()).isZero();
    }

    @Test
    void rejectsInvalidRequestFields() {
        ProviderExecutionRequest invalid = new ProviderExecutionRequest(
                501L, "northstar", 0, "USD", "US", "retail", "card", "web");
        var response = http.postForEntity(endpoint(), authorized(invalid), String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.BAD_REQUEST);
        assertThat(repository.count()).isZero();
    }

    private ProviderExecutionRequest request(String providerKey) {
        return new ProviderExecutionRequest(501L, providerKey, 12_500, "USD", "US", "retail", "card", "web");
    }

    private HttpEntity<ProviderExecutionRequest> authorized(ProviderExecutionRequest request) {
        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.APPLICATION_JSON);
        headers.set("X-Service-Token", SERVICE_TOKEN);
        return new HttpEntity<>(request, headers);
    }

    private String endpoint() {
        return "http://localhost:" + port + "/internal/v1/provider-executions";
    }
}
