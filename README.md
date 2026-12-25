# SmartRoute Checkout: ML-Assisted Payment Routing

A checkout platform that routes each simulated payment across eligible providers, records the decision, and learns from outcomes in background work.

## Problem

A merchant with multiple payment providers can lose successful checkouts or pay more than necessary when every transaction follows the same fixed route. SmartRoute Checkout ranks eligible providers using simulated historical outcomes while protecting checkout with strict timeouts and a deterministic fallback.

## Stack

- **React + TypeScript** checkout and merchant operations page
- **Ruby on Rails API** for checkout lifecycle, merchant idempotency, ML-based routing, and fallback decisions
- **Java 17 + Spring Boot + Spring AI** provider execution microservice and MCP server, with Spring Data JPA and service-token security
- **PostgreSQL** for payment attempts and routing decisions
- **Sidekiq + Redis** for asynchronous outcome processing
- **Python + scikit-learn + FastAPI** for synthetic-data training and provider scoring

## Run with Docker Compose

### Required for the full stack

- Docker Engine or Docker Desktop with Docker Compose v2
- Git, to clone or update the project

Docker builds the React, Rails, Java, and Python images. You do not need to install Ruby, Node.js, Java, Python, PostgreSQL, or Redis on the host for this run mode.

### Optional local development tools

| Area | Tools |
| --- | --- |
| React UI | Node.js 24 and npm |
| Rails API and Sidekiq | Ruby 3.3, Bundler, PostgreSQL client libraries |
| Java API and MCP server | JDK 17 or later and Maven 3.9+ |
| ML API and notebooks | Docker handles both; Python 3.12 and pip are needed only to run them directly on the host |
| Java integration tests | Docker plus JDK 17+ and Maven 3.9+ (Testcontainers starts PostgreSQL) |
| Kubernetes deployment | `kubectl`, a configured AKS/EKS cluster, an ingress controller, and a container registry |

### Start the stack

```sh
docker compose up --build
```

Open the checkout at `http://localhost:5173`. Rails is at `http://localhost:3000`; the Java service and MCP endpoint are at `http://localhost:8081` and `http://localhost:8081/mcp`; the ML service health endpoint is at `http://localhost:8000/health`.

On first start, the ML container generates clearly labeled synthetic provider outcomes and trains an initial model. Rails prepares its database tables; Java creates its separate `provider_executions` table in the same local PostgreSQL database. Rails accepts an `Idempotency-Key`, selects a provider from ML scores, and falls back to a rules-based route when scoring is unavailable. Java simulates the selected provider execution and returns a normalized result.

To create another offline training set manually:

```sh
cd ml
python generate_data.py
python train_model.py
```

## What the first slice includes

- Checkout form with amount, country, currency, merchant category, payment method, and channel.
- Java provider execution simulator with deterministic outcomes and different provider success, latency, and fee profiles.
- Idempotent payment attempt creation.
- Idempotent Java execution keyed by payment attempt, with a database uniqueness constraint.
- Internal Rails-to-Java REST call protected by a service token.
- Spring AI MCP server over Streamable HTTP, protected by a separate MCP service token.
- ML provider scores with cold-start priors and a Rails fallback.
- Background outcome submission from Sidekiq; the ML service retrains after batches of simulated outcomes using inverse-propensity weights.
- A 10% simulated exploration policy records how likely each provider was to be selected, so training can account for the fact that only the selected provider's outcome is observed at checkout.
- Merchant view of recent attempts and selected providers.

## System design

### High-level design

The browser owns the checkout experience. Rails owns the checkout workflow, merchant idempotency, and routing decision. The ML service estimates success probability for each eligible provider using transaction context. The Java Spring Boot service owns provider execution and exposes checkout tools through Spring AI's MCP server. PostgreSQL stores separate Rails payment-attempt and Java provider-execution records; Sidekiq and Redis carry asynchronous outcome work. Provider adapters are simulated in this project.

```mermaid
flowchart TD
  Shopper --> React[React checkout]
  React --> Rails[Rails API]
  Rails --> DB[(PostgreSQL)]
  Rails --> ML[Python scoring API]
  Rails --> Java[Java Spring Boot execution and MCP service]
  Java --> Provider[Provider simulators]
  Java --> DB
  AIClient[AI client] --> MCP[Spring AI MCP endpoint]
  MCP --> Rails
  Rails --> Queue[Sidekiq and Redis]
  Queue --> ML
```

The checkout request is synchronous through routing and the simulated provider response. Rails persists an idempotent payment attempt, requests provider scores with a strict timeout, chooses an eligible provider, and calls the Java execution service. Java invokes the selected simulator, persists the execution, and returns a normalized result. If scoring is unavailable, Rails uses its deterministic rules-based fallback. If Java cannot produce a definitive result, Rails records the payment attempt as `unknown` and does not train ML on it. Outcome handling and model updates happen asynchronously.

### Low-level design by component

| Component | Main responsibilities and design |
| --- | --- |
| **React frontend** | `App.tsx` owns checkout and recent-attempt views. Hooks (`useState`, `useEffect`, `useRef`) manage form state, loading/error states, and refresh behavior. Typed `fetch` calls use REST endpoints. A generated `Idempotency-Key` is sent with checkout submission so retries do not create duplicate attempts. This first slice uses local component state; a global state library is unnecessary for the current UI. |
| **Rails API** | Controllers validate public checkout input and return API responses. `CheckoutService` coordinates merchant idempotency, scoring, route choice, and persistence. `ProviderRouter` ranks eligible providers and applies fallback rules. `ProviderExecutionClient` makes a bounded-time REST call to Java. `PaymentAttempt` stores the checkout decision and final status. A unique merchant/idempotency-key constraint protects retries. |
| **Java execution and MCP service** | The Java 17+ Spring Boot REST API receives the selected provider and payment-attempt ID from Rails, executes a simulated authorization, and returns a normalized result. Spring AI exposes MCP tools over Streamable HTTP; these tools call Rails rather than writing payment records. Java records define request/response DTOs. Spring Data JPA persists `ProviderExecution`; Flyway owns the schema migration. Separate service-token checks protect execution and MCP endpoints. Externalized configuration controls service URLs, tokens, database, and bounded Tomcat threads. A unique payment-attempt constraint prevents duplicate execution rows across replicas. |
| **Java implementation practice** | Streams find a configured provider profile; records model immutable API messages; transaction boundaries and the database uniqueness constraint handle concurrent duplicate requests. The Tomcat thread pool is bounded in configuration. JVM concerns include container-aware heap sizing and observing heap, threads, and garbage collection. The service does not fan out concurrent provider calls because routing selects one provider. |
| **ML service** | FastAPI accepts checkout context and candidate provider names, applies the same feature-building and preprocessing pipeline used in training, and returns one success probability per candidate plus model metadata. Logistic Regression is the current selected baseline. The model is loaded as a versioned artifact; provider priors support cold-start or missing-score cases. |
| **Training and feedback** | The generator creates synthetic checkout/provider examples. The target is whether a particular checkout-provider attempt succeeds. Rails submits the observed selected-provider outcome to Sidekiq after the response. The worker sends the labeled observation to the ML service, which can update/retrain from accumulated data. The selection propensity is recorded to account for selection bias in this simulator. |
| **Persistence and jobs** | PostgreSQL stores payment attempts and routing results. Redis backs Sidekiq. The background job is not on the checkout response path, so training work does not add checkout latency. |

### How ML connects to the app

1. React submits checkout context to Rails: amount, country, currency, merchant category, payment method, channel, and an idempotency key.
2. Rails builds the list of eligible providers and sends the context plus candidates to the ML scoring endpoint.
3. ML returns estimated success probabilities. Rails combines them with eligibility and routing policy, then selects a provider. The model recommends; Rails retains the final decision and fallback behavior.
4. Rails sends the selected provider and payment-attempt ID to the Java service. Java executes the simulated provider call and returns a normalized result; Rails records the overall payment attempt.
5. Rails enqueues the observed outcome for background processing. The ML side records the label and uses it in later model updates.

The supervised row is a **checkout context × candidate provider** pair; `succeeded` is the binary label. The model predicts the probability that a provider succeeds for that context. This is binary classification even though the context includes categorical features such as country, payment method, category, and channel. The prediction is a routing signal, not an authorization guarantee.

The Java service is a separate backend boundary, not a second public checkout API. Rails remains the public checkout API and routing owner; Java owns provider execution. Rails owns `payment_attempts`; Java owns `provider_executions`. They currently use separate tables in one local PostgreSQL database, with each service writing only its own records. The Spring AI MCP endpoint gives an AI client a separate tool interface to Rails operations. The AI model decides when to call a tool; Rails and Java still enforce their own validation and payment rules.

### Java service contract

Rails calls `POST /internal/v1/provider-executions` with `X-Service-Token` and the payment-attempt ID, selected provider, amount, currency, and pre-routing context. Java returns the execution status, simulated provider reference, latency, fee, and whether it replayed an existing execution. A malformed request returns `400`, an unsupported provider returns `422`, and a duplicate execution conflict returns `409`. The unique payment-attempt constraint is the cross-replica guard; Rails' merchant idempotency key remains the public checkout guard.

### AI tools through Spring AI MCP

The Java service hosts a Spring AI MCP server using Streamable HTTP at `/mcp`. It exposes three tools:

- `list_recent_payment_attempts` reads recent attempts from Rails.
- `get_payment_attempt` reads an attempt and its routing decision from Rails.
- `create_simulated_checkout` asks Rails to create a simulated checkout. The tool requires an idempotency key and does not process a real payment.

The MCP endpoint requires `X-Mcp-Service-Token`; provider execution uses the separate `X-Service-Token`. Set both tokens through environment variables locally and Kubernetes Secrets in a cluster. Connect an MCP client to `http://localhost:8081/mcp` and configure the `X-Mcp-Service-Token` header. The server exposes tools to an AI client; this project does not host an LLM or give the model direct database access.

### Scaling and reliability

| Area | Scaling approach |
| --- | --- |
| **Frontend** | Build static assets and serve them through a CDN/object storage. This keeps UI traffic away from Rails application processes. |
| **Rails API** | Keep API instances stateless and scale replicas horizontally behind an ingress/load balancer. Store idempotency and attempt state in PostgreSQL rather than process memory. Set request and ML-client timeouts, and preserve the rules-based route when ML is slow or unavailable. |
| **Java service** | Run stateless Spring Boot replicas behind internal service discovery. Bound request threads and any executor pools, set connection/read timeouts, and use database uniqueness for duplicate execution protection across replicas. Scale independently from Rails. Keep service credentials and provider configuration outside the image. |
| **PostgreSQL** | Add indexes for merchant plus creation time, status, and the unique idempotency key. Keep payment attempts as the source of truth. For growth, use connection pooling, query/partition strategy based on measured volume, and read replicas for reporting queries. |
| **Sidekiq/Redis** | Scale worker replicas separately from Rails web replicas. Make outcome jobs idempotent, retry transient failures with backoff, and move exhausted jobs to a dead-letter/review path. Monitor queue depth and job age. Redis should be managed and configured for availability in a deployed environment. |
| **ML scoring** | Keep scoring stateless and horizontally scalable. Load the same immutable model artifact in each replica, with a model version in responses/logs. Use strict timeouts and fallback priors/rules. If traffic or model size grows, batch candidate scoring and cache only safe, short-lived computations. |
| **Deployment** | The included AKS/EKS example uses plain Kubernetes YAML. Scale frontend, Rails, Java, worker, and ML deployments independently using measured CPU, latency, and queue-depth signals. PostgreSQL and Redis are external managed services; do not treat a single pod or local disk as durable shared state. Java schema changes run through Flyway; Rails schema preparation remains a separate startup step in this demo. |

For production-grade payment routing, the next resilience work is explicit provider circuit-breaker state, rate limiting/load shedding, reconciliation for uncertain outcomes, durable model/data versioning, metrics and alerts, and load/incident drills. These are design targets, not implemented features in the current slice. Synthetic outcomes and the simulator are for learning and interview discussion only.

## Limits and next steps

All payment outcomes are simulated. There is no card collection, real provider integration, or claim of real-world approval lift. The 10% exploration policy is simulator-only. The current sample is an interview project foundation, not a production payment system. Reconciliation, explicit circuit-breaker state, rate limiting/load shedding, detailed metrics and alerting, and load/incident drills are defined in [docs/system-design.md](docs/system-design.md) and should be implemented as the next resilience slice.

## Layout

- `backend/` — Rails API and payment domain
- `java-backend/` — Java 17+ Spring Boot provider execution service
- `frontend/` — React checkout and operations UI
- `ml/` — synthetic data generation, training, and scoring API
- `docs/` — problem scope and system design

## Kubernetes deployment

For a simple AKS/EKS deployment, see [k8s/README.md](k8s/README.md). It uses plain Kubernetes YAML and `kubectl apply`; Helm is not required.

## ML notebooks

The ML walkthrough is split into two notebooks, following the model-selection/final-evaluation separation in the example project:

- `ml/notebooks/01_model_selection.ipynb` starts from the checkout decision, derives the supervised label and row, checks leakage, then compares Logistic Regression and Random Forest on validation data.
- `ml/notebooks/02_final_evaluation.ipynb` evaluates the selected model on the held-out final time period and compares checkout-level routing outcomes with fixed-provider baselines.

To run the notebooks in Docker alongside the full stack, start the optional Compose profile:

```sh
docker compose --profile notebooks up --build
```

Open `http://localhost:8888/lab` and enter the local token `local-notebook-token`. The notebooks are mounted from `ml/notebooks`, so edits remain in the project folder. The normal `docker compose up --build` command does not start Jupyter.

To run the notebooks directly on the host instead, install the notebook dependencies and open JupyterLab:

```sh
python -m pip install -r ml/requirements-notebooks.txt
python ml/generate_data.py
jupyter lab ml/notebooks
```

## Java API integration tests

Run the Spring Boot API integration suite from the Java service directory:

```sh
cd java-backend
mvn test
```

The suite starts a disposable PostgreSQL 16 container with Testcontainers and runs the real HTTP API against it. It covers a successful provider execution, persistence and idempotent replay, execution-token authentication, MCP endpoint token protection, unsupported providers, and invalid request fields. Docker must be available; the test class is marked to skip when Docker is unavailable. This suite does not boot the full Rails-to-Java stack.
