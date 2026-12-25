# System Design: SmartRoute Checkout — Resilient Payment Routing

For class-level detail, patterns, and the state machine, see [low-level-design.md](low-level-design.md).

## Components

- **React client:** checkout submission and merchant operations view.
- **Rails API:** public checkout lifecycle, merchant idempotency, provider eligibility, ML-backed routing policy, and fallback decisions. Exposes REST and GraphQL (`POST /api/v1/graphql`) over the same services, and validates OAuth bearer tokens for the operations endpoints.
- **OIDC provider (Keycloak locally):** issues access tokens. Browser users sign in with authorization code + PKCE; the MCP server uses client credentials. Rails verifies tokens against the provider's JWKS. In Kubernetes the provider is external.
- **Java 17 + Spring Boot:** internal provider execution API, simulated provider adapters, execution persistence, and service-to-service authentication.
- **Spring AI MCP server:** exposes safe checkout tools to an AI client over Streamable HTTP; tools call Rails APIs with an OAuth client-credentials token and do not access payment tables directly.
- **PostgreSQL:** Rails-owned payment attempts and Java-owned provider execution records. The local project uses one database with separate tables; each service writes only its own records.
- **Background worker:** processes outcomes, updates aggregates, and triggers model refresh.
- **ML component:** trains and evaluates a provider-success model from simulated outcomes; exposes bounded scoring or exports a versioned model artifact for Rails to load.
- **Provider simulators:** deterministic test adapters that can approve, decline, or time out based on configuration and seeded scenarios.

## Checkout path

1. Client submits order and idempotency key (REST header, or the `idempotencyKey` field of the GraphQL `createCheckout` mutation).
2. Rails validates the order (supported values, amount between 1 and 100,000,000 cents, key length) and returns the existing payment attempt for a repeated key. A repeated key with a different request is a conflict.
3. For a new attempt Rails routes first: the router ranks eligible providers using model scores; on timeout or invalid scores it uses a rules-based fallback. It records the scores, model version, and the exact selection propensity.
4. Rails persists the attempt as `pending` **with the provider and routing decision already stored**, so a retry always goes to the same provider.
5. Rails calls Java with the stored provider and stable payment-attempt ID.
6. Java executes the provider simulator idempotently (unique per attempt, one transaction), persists the execution, and returns a normalized response. A different provider for an already executed attempt is a conflict.
7. Rails records the status: `succeeded` or `declined` from Java; `failed` if Java rejected the request (terminal 4xx); `unknown` if Java could not provide a definitive result (timeout, 5xx, or a retryable 401/403/408/429). `unknown` is never treated as a decline or an ML label.
8. A replay with the same key returns a final status as is, and re-drives a `pending` or `unknown` attempt with the stored provider and the same attempt ID. Java's idempotency makes this safe.
9. After a `succeeded` or `declined` result Rails queues the outcome for background model feedback. A failed enqueue is logged and does not fail the payment.

## AI tool path

An MCP client calls the Java service at `/mcp` with `X-Mcp-Service-Token`. Spring AI exposes read tools for recent attempts and attempt details plus a simulated-checkout tool that requires a stable idempotency key. The MCP tool methods call the Rails API with a cached OAuth client-credentials token whose `ops` role authorizes the read tools; if the token cannot be obtained the tool returns an error and makes no call. The AI client does not connect to PostgreSQL or choose providers directly; Rails continues to own routing and Java continues to own execution.

## Interfaces and access control

| Interface | Who | Authentication |
| --- | --- | --- |
| `POST /api/v1/checkout` (REST) and GraphQL `createCheckout` | Shoppers (public) | None; protected by idempotency, validation, and size limits |
| `GET /api/v1/payment_attempts[/:id]` (REST) and GraphQL `paymentAttempts` / `paymentAttempt` | Merchants, operators | OAuth bearer token (RS256 JWT): issuer, audience, expiry, signature. Role `ops` sees every merchant; role `merchant` sees only attempts matching its `merchant_id` claim. 401 invalid token, 403 no usable role, 503 identity provider unavailable |
| `POST /internal/v1/provider-executions` (Java) | Rails only | `X-Service-Token`, internal network |
| `/mcp` (Java) | AI clients | `X-Mcp-Service-Token`; not routed through the public ingress |
| ML `/outcomes`, `/train` | Rails worker | `X-Service-Token` (`ML_SERVICE_TOKEN`); fails closed when unset |

GraphQL limits: query depth 8, complexity 300, 5 second timeout, 10,000-character queries, page size at most 100, introspection disabled in production. Expected checkout failures are typed union members, not top-level errors. Tokens are never logged.

## Important design choices

- **Do not let the model own payment correctness.** Rails enforces eligibility, idempotency, amount/currency validation, and allowed state transitions.
- **Bound model influence.** The scorer ranks only eligible providers; it cannot invent a route or bypass merchant constraints.
- **Keep a fallback.** A model timeout or bad response must not strand checkout. Fallback policy and model version are recorded for every decision.
- **Keep service ownership clear.** Rails owns checkout and routing; Java owns provider execution. Rails does not write Java execution records, and Java does not make ML routing decisions.
- **Expose bounded AI tools.** MCP exposes named operations rather than raw SQL or arbitrary URLs. A separate MCP token protects the endpoint, and checkout creation remains synthetic and idempotent.
- **Avoid learning only from the provider already preferred.** The simulator creates paired synthetic outcomes for every candidate provider. During simulated checkout only, 10% of decisions explore another eligible provider; each decision records its exact selection propensity (0.90 for the best provider, 0.10 split across the others), and observed outcomes use inverse-propensity weights during retraining. Do not enable this exploration on real payment traffic without a separately reviewed experiment and safety policy.
- **Use synthetic signals carefully.** Start with features available before routing: amount band, country/currency, merchant category, payment method, checkout channel, and provider health. Do not train on the outcome being predicted or use post-attempt fields at decision time.
- **Separate training from serving.** Retrain asynchronously. A retrain fits a candidate on older rows, compares it with the serving model on a holdout of the newest synthetic and observed rows, and promotes it only if its Brier score is within 0.002 of the serving model's or better. The new artifact gets a timestamped version and is written atomically; an unreadable artifact leaves the current model in place.
- **Model limitations.** Synthetic data can validate plumbing and evaluation logic, not demonstrate real approval lift.

## Reliability and consistency

Implemented now:

- Unique idempotency key per merchant (database unique index); a changed request under a used key is a conflict.
- The attempt and its routing decision are persisted before provider invocation, and the attempt ID is the stable retry and Java idempotency key.
- Explicit connection, read, and write deadlines on model, provider, and OAuth token calls.
- A provider timeout is an `unknown` outcome, not a decline. A replay re-drives it with the same attempt and provider; Java's unique constraint prevents duplicate execution records across replicas, and a concurrent duplicate or a different provider receives a conflict.
- Provider rejections (4xx) are terminal `failed` and are not retried; transient failures are retryable.
- Outcome delivery to ML retries with backoff and treats non-2xx responses as failures; ML dedupes by attempt ID, so retries are safe.
- Rails keeps serving checkout when ML or Redis is unavailable (rules fallback; failed enqueue is logged).

Design targets, not yet implemented:

- A background sweeper (and reconciliation against each provider simulator's ledger) for attempts abandoned in `pending` or `unknown` that are never replayed, with anomalies exposed in the operations view.
- Persist outcome events transactionally with payment state and publish through an outbox, so a lost enqueue cannot drop a learning signal.
- A circuit breaker per provider route with observable state, bounded concurrency, rate limiting, and load shedding.
- Bounded retries with backoff and jitter for provider calls (today a retry happens when the client replays).

## Observability and operations

- Emit structured JSON logs with a correlation ID carried from checkout request through payment attempt, provider call, and background jobs. Never log card data or sensitive payment credentials.
- Track the four golden signals for checkout and each provider route: latency, traffic, errors, and saturation. Separate expected payment declines from unexpected system/provider errors.
- Alert on rising provider timeouts, circuit-breaker opens, checkout latency, queue age/depth, error rates, and unresolved reconciliation anomalies.
- Add a load-test profile using the provider simulators with configurable latency and failure distributions. Test normal load, bursts, provider degradation, model timeout, and capacity exhaustion; verify fallback and load-shedding behavior.
- Include an incident runbook for provider degradation and checkout overload. Record a short incident timeline and follow-up actions after a resilience drill or simulated outage.

## Deployment

- Use plain Kubernetes manifests for the first AKS/EKS deployment: one namespace file and one workload file. No Helm chart is required for this project size.
- Deploy the Java execution API separately from Rails and keep it internal to the cluster. Inject its shared service token from a Secret; only the health endpoint is unauthenticated.
- Do not route `/mcp` through the public ingress. Reach it by port-forward or an internal-only route, with the MCP service token and OAuth client secret in Secrets. Keep both out of the frontend and source control.
- Use an external OIDC provider in the cluster (Keycloak is only run locally by Compose). Configure `OIDC_ISSUER`, `OIDC_JWKS_URL`, `OIDC_AUDIENCE`, and the MCP client settings; the ingress `/api` path covers REST and GraphQL.
- Keep PostgreSQL and Redis as managed services outside the cluster; inject credentials through Kubernetes Secrets or the cloud provider's secret integration.
- Persist the ML dataset and model on a volume while the service is single-replica. A multi-replica design needs shared durable outcome storage and coordinated model artifact publication.
- Build and publish the Rails API, Java execution, frontend, and ML images to the selected registry, then apply the manifests with `kubectl`. Cloud credentials, registry access, DNS, TLS, and cluster settings are environment-specific.

## Tests

- **Java:** a Spring Boot integration suite using Testcontainers PostgreSQL exercises the HTTP endpoint, Flyway migration, JPA persistence, replay/idempotency, provider-mismatch conflict, execution and MCP token protection, and request validation; `RailsTokenProviderTest` covers the OAuth token cache. Run with `cd java-backend && mvn test`. Docker is required and the suite fails, not skips, without it.
- **Rails** (minitest, needs Postgres): replay and re-drive of `unknown`/`pending`, terminal `failed`, conflicts, input validation, router fallback and propensity, bearer-token verification (wrong issuer, audience, expired, foreign key), merchant scoping, and GraphQL auth, pagination, typed errors, and limits.
- **ML** (pytest): service-token auth, outcome dedupe across restarts, cold-start scoring, corrupt-model handling, and the promotion gate against a poisoned batch.
- **Frontend** (Vitest): the idempotency-key rule (kept on `pending`/`unknown` and on request errors, rotated on a final status) against a mocked API.
- **End-to-end** (Playwright plus the MCP TypeScript client, run against the Compose stack): REST and GraphQL idempotency, the checkout and sign-in UI, the MCP tool flow as an AI client would use it, and an opt-in failure-recovery test that stops the Java service and verifies the `unknown` to resolved path.
- **Not covered yet:** ML retraining through the live stack, and load or incident drills.

## Design discussion prompts

- How would you prevent duplicate charges if the client retries after a timeout?
- What data belongs in the routing decision record for auditability and replay?
- How should the system distinguish a provider decline from a network timeout?
- How do you avoid training/label leakage and evaluate the model against a baseline?
- What happens if a provider becomes unhealthy or the model produces stale scores?
- How do Rails and Java preserve one payment attempt across duplicate checkout calls and ambiguous provider timeouts?
- How do timeouts, circuit breakers, and load shedding protect checkout during a provider outage or traffic spike?
- How will metrics and correlation IDs help distinguish a provider decline from a system failure?
- How will reconciliation detect an ambiguous timeout where the provider processed a payment but Rails did not receive the response?
- What load test and incident drill would give confidence in the fallback path?
- At what scale would you separate the ML scorer or provider adapters into services, and what operational cost does that add?
