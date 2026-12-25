# System Design: SmartRoute Checkout — ML-Assisted Payment Routing

## Components

- **React client:** checkout submission and merchant operations view.
- **Rails API:** public checkout lifecycle, merchant idempotency, provider eligibility, ML-backed routing policy, and fallback decisions.
- **Java 17 + Spring Boot:** internal provider execution API, simulated provider adapters, execution persistence, and service-to-service authentication.
- **Spring AI MCP server:** exposes safe checkout tools to an AI client over Streamable HTTP; tools call Rails APIs and do not access payment tables directly.
- **PostgreSQL:** Rails-owned payment attempts and Java-owned provider execution records. The local project uses one database with separate tables; each service writes only its own records.
- **Background worker:** processes outcomes, updates aggregates, and triggers model refresh.
- **ML component:** trains and evaluates a provider-success model from simulated outcomes; exposes bounded scoring or exports a versioned model artifact for Rails to load.
- **Provider simulators:** deterministic test adapters that can approve, decline, or time out based on configuration and seeded scenarios.

## Checkout path

1. Client submits order and idempotency key.
2. Rails validates the order and creates or returns the existing payment attempt.
3. Rails filters providers by availability and merchant configuration.
4. Router ranks eligible providers using model scores; on timeout or invalid scores, use a rules-based fallback.
5. Rails calls Java with the selected provider and stable payment-attempt ID.
6. Java executes the provider simulator idempotently, persists the execution, and returns a normalized response.
7. Rails records the overall payment status and returns the customer-facing outcome. If Java cannot provide a definitive result, Rails records `unknown` and does not treat it as a decline or ML label.
8. Rails queues a known outcome for background model feedback.

## AI tool path

An MCP client calls the Java service at `/mcp` with `X-Mcp-Service-Token`. Spring AI exposes read tools for recent attempts and attempt details plus a simulated-checkout tool that requires a stable idempotency key. The MCP tool methods call the Rails API. The AI client does not connect to PostgreSQL or choose providers directly; Rails continues to own routing and Java continues to own execution.

## Important design choices

- **Do not let the model own payment correctness.** Rails enforces eligibility, idempotency, amount/currency validation, and allowed state transitions.
- **Bound model influence.** The scorer ranks only eligible providers; it cannot invent a route or bypass merchant constraints.
- **Keep a fallback.** A model timeout or bad response must not strand checkout. Fallback policy and model version are recorded for every decision.
- **Keep service ownership clear.** Rails owns checkout and routing; Java owns provider execution. Rails does not write Java execution records, and Java does not make ML routing decisions.
- **Expose bounded AI tools.** MCP exposes named operations rather than raw SQL or arbitrary URLs. A separate MCP token protects the endpoint, and checkout creation remains synthetic and idempotent.
- **Avoid learning only from the provider already preferred.** The simulator creates paired synthetic outcomes for every candidate provider. During simulated checkout only, 10% of decisions explore another eligible provider; each decision records its selection propensity, and observed outcomes use inverse-propensity weights during retraining. Do not enable this exploration on real payment traffic without a separately reviewed experiment and safety policy.
- **Use synthetic signals carefully.** Start with features available before routing: amount band, country/currency, merchant category, payment method, checkout channel, and provider health. Do not train on the outcome being predicted or use post-attempt fields at decision time.
- **Separate training from serving.** Retrain asynchronously; deploy a versioned artifact only after evaluation against a fixed baseline.
- **Model limitations.** Synthetic data can validate plumbing and evaluation logic, not demonstrate real approval lift.

## Reliability and consistency

- Enforce a unique idempotency key per merchant and request scope.
- Persist the payment attempt before provider invocation and use its stable ID for retries.
- Set explicit connection, write, read, and overall request deadlines for provider and model calls. Keep the checkout deadline within a customer-facing latency budget.
- Treat provider timeout as an unknown outcome, not a decline. Resolve ambiguous outcomes through idempotent retry or reconciliation before creating another attempt.
- Use the payment-attempt ID as the Java execution idempotency key and a database uniqueness constraint to prevent duplicate execution records across service replicas. A concurrent duplicate receives a conflict response for later resolution.
- Add a circuit breaker per provider route. When a route is unhealthy, fail fast and route only to other eligible providers. Keep breaker state and fallback decisions observable.
- Bound concurrent provider calls and background queue sizes. Apply rate limits and load shedding when capacity is exhausted instead of allowing requests and queues to grow without limit.
- Use bounded retries with backoff and jitter for transient failures; do not retry permanent declines. Ensure retries use the same stable attempt and provider idempotency key.
- Persist outcome events transactionally with payment state, then publish/process them through an outbox so background work is not lost between a database commit and queue publication.
- Make outcome processing idempotent. Reconcile local payment attempts against each provider simulator's ledger, record mismatches as anomalies, and expose unresolved anomalies in the operations view.

## Observability and operations

- Emit structured JSON logs with a correlation ID carried from checkout request through payment attempt, provider call, and background jobs. Never log card data or sensitive payment credentials.
- Track the four golden signals for checkout and each provider route: latency, traffic, errors, and saturation. Separate expected payment declines from unexpected system/provider errors.
- Alert on rising provider timeouts, circuit-breaker opens, checkout latency, queue age/depth, error rates, and unresolved reconciliation anomalies.
- Add a load-test profile using the provider simulators with configurable latency and failure distributions. Test normal load, bursts, provider degradation, model timeout, and capacity exhaustion; verify fallback and load-shedding behavior.
- Include an incident runbook for provider degradation and checkout overload. Record a short incident timeline and follow-up actions after a resilience drill or simulated outage.

## Deployment

- Use plain Kubernetes manifests for the first AKS/EKS deployment: one namespace file and one workload file. No Helm chart is required for this project size.
- Deploy the Java execution API separately from Rails and keep it internal to the cluster. Inject its shared service token from a Secret; only the health endpoint is unauthenticated.
- Route `/mcp` to the Java service over TLS and require the MCP service token. Keep the token out of the frontend and source control.
- Keep PostgreSQL and Redis as managed services outside the cluster; inject credentials through Kubernetes Secrets or the cloud provider's secret integration.
- Persist the ML dataset and model on a volume while the service is single-replica. A multi-replica design needs shared durable outcome storage and coordinated model artifact publication.
- Build and publish the Rails API, Java execution, frontend, and ML images to the selected registry, then apply the manifests with `kubectl`. Cloud credentials, registry access, DNS, TLS, and cluster settings are environment-specific.

## API integration tests

- The Java execution API and MCP endpoint have a Spring Boot integration suite using Testcontainers PostgreSQL. It exercises the HTTP endpoint, Flyway schema migration, JPA persistence, replay/idempotency, execution and MCP token protection, and request validation.
- Run it with `cd java-backend && mvn test`. Docker is required to start the disposable PostgreSQL container; the suite skips if Docker is unavailable.
- The suite tests the Java API independently. It does not yet boot the complete Rails-to-Java application stack.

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
