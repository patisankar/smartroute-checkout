# Low-Level Design: SmartRoute Checkout

This document describes the classes, their responsibilities, the design patterns and SOLID principles they apply, and the known weak spots. For the architecture overview, see [system-design.md](system-design.md). All providers and data are simulated; no real payments are processed.

## 0. React client

The client is a single component, [App.tsx](../frontend/src/App.tsx). It has little structure, so the reliability logic around the idempotency key matters most.

| Pattern | Where |
| --- | --- |
| Controlled components | Every input and select is bound to `useState` |
| Idempotency-key handling | The key is held in state and mirrored in a `useRef`. It rotates only after `succeeded`, `declined` or `failed`, so retrying a `pending` or `unknown` attempt replays the same one |
| Busy-flag guard | `busy` disables the Pay button to prevent double submits |
| Graceful degradation | A failed activity-list fetch does not block checkout |
| Authorization-code flow with PKCE | [auth.ts](../frontend/src/auth.ts) (`oidc-client-ts`). Tokens stay in memory, only redirect state is in `sessionStorage`; a reload signs in again through the provider's SSO session. The checkout form works without signing in |
| Build-time configuration | `VITE_API_URL`, `VITE_OIDC_AUTHORITY`, `VITE_OIDC_CLIENT_ID` |

Gaps: the access token is not refreshed silently (after it expires the merchant view asks you to sign in again), no component decomposition, no data-fetching layer (a custom hook or React Query), and no status polling for `pending` or `unknown`. Tests: Vitest covers the key-rotation rule in `checkout.ts` and the form against a mocked API; Playwright covers the real flow.

## 1. Rails API (checkout owner)

```mermaid
classDiagram
  class CheckoutController {
    +create()
  }
  class Authentication {
    <<concern>>
    +authenticate()
    +visible_attempts()
  }
  class JwtVerifier {
    +verify(token)
  }
  class AuthContext {
    +authorized()
    +visible_attempts()
  }
  class GraphqlController {
    +execute()
  }
  class SmartCheckoutSchema {
    max_depth
    max_complexity
  }
  class CreateCheckout {
    <<mutation>>
    +resolve(input)
  }
  class PaymentAttemptsController {
    +index()
    +show()
  }
  class CheckoutService {
    +call()
    -create_attempt()
    -resume(attempt)
    -execute(attempt)
    -validate_replay(attempt)
    -enqueue_outcome(attempt)
  }
  class ProviderRouter {
    +choose()
    -score_with_model()
    -fallback_provider()
  }
  class ProviderExecutionClient {
    +execute()
    -service_token()
  }
  class PaymentAttempt {
    <<ActiveRecord>>
    status
    routing_decision
  }
  class RoutingOutcomeJob {
    +perform(attempt_id)
  }
  class ProviderExecutionError
  class ProviderRejectedError
  class IdempotencyConflictError

  CheckoutController --> CheckoutService
  PaymentAttemptsController ..|> Authentication
  Authentication --> JwtVerifier
  Authentication --> AuthContext
  GraphqlController --> JwtVerifier
  GraphqlController --> SmartCheckoutSchema
  SmartCheckoutSchema --> AuthContext
  SmartCheckoutSchema --> CreateCheckout
  CreateCheckout --> CheckoutService
  CheckoutService --> ProviderRouter
  CheckoutService --> ProviderExecutionClient
  CheckoutService --> PaymentAttempt
  CheckoutService ..> RoutingOutcomeJob : enqueues
  ProviderRejectedError --|> ProviderExecutionError
  ProviderExecutionClient ..> ProviderExecutionError : raises
```

| Class | Responsibility | Pattern |
| --- | --- | --- |
| `CheckoutController` | Reads the `Idempotency-Key`, maps service errors to HTTP status | Thin controller |
| `CheckoutService` | One checkout: replay check, persist, execute, record result | Service object, idempotent receiver |
| `ProviderRouter` | Chooses a provider from ML scores, or rules if scoring fails; logs the selection propensity | Fallback, informal strategy |
| `ProviderExecutionClient` | HTTP call to the Java service; turns failures into `ProviderExecutionError` or `ProviderRejectedError` | Gateway / adapter |
| `PaymentAttempt` | Persistence and the `status` enum | Active Record, light state machine |
| `RoutingOutcomeJob` | Sends the final outcome to ML; raises on non-2xx so retries happen | Async worker with retry |
| `Authentication` | Bearer-token check for non-public endpoints. `ops` sees every merchant, `merchant` only attempts matching the token's `merchant_id`. 401 invalid token, 403 no usable role, 503 identity provider unavailable | Interceptor (`before_action`) |
| `AuthContext` | Roles, `merchant_id` and `visible_attempts` from verified claims; shared by REST and GraphQL so both apply identical rules | Policy object |
| `GraphqlController` + `SmartCheckoutSchema` | `POST /api/v1/graphql` (graphql-ruby). Anonymous allowed; an invalid token is a 401. Queries `paymentAttempts` (cursor-paginated, max 100) and `paymentAttempt` check roles per field; mutation `createCheckout` is public and delegates to `CheckoutService`, returning a union `CheckoutReceipt \| IdempotencyConflict \| InvalidCheckout`. Limits: depth 8, complexity 300, 5s timeout, 10,000-character queries, introspection off in production | Adapter over the same service layer |
| `JwtVerifier` | Validates RS256 signature, issuer, audience and expiry; caches the provider's JWKS, with a rate-limited refresh on an unknown `kid` | Adapter over the OIDC provider |

## 2. Java execution and MCP service (provider execution owner)

```mermaid
classDiagram
  class ServiceTokenFilter {
    +doFilterInternal()
  }
  class ProviderExecutionController {
    +execute(request)
  }
  class ProviderExecutionService {
    +execute(request)
    -score()
  }
  class ProviderProfile {
    <<record>>
    +successProbability(request)
  }
  class ProviderExecutionRepository {
    <<interface>>
    +findByPaymentAttemptId()
  }
  class ProviderExecution {
    <<entity>>
  }
  class RailsTokenProvider {
    +token()
  }
  class CheckoutMcpTools {
    +createSimulatedCheckout()
    +getPaymentAttempt()
    +listRecentPaymentAttempts()
  }
  class ApiExceptionHandler {
    <<advice>>
  }
  class RailsApi {
    <<external>>
  }

  ServiceTokenFilter ..> ProviderExecutionController : guards
  ProviderExecutionController --> ProviderExecutionService
  ProviderExecutionService --> ProviderExecutionRepository
  ProviderExecutionService *-- ProviderProfile
  ProviderExecutionRepository --> ProviderExecution
  CheckoutMcpTools --> RailsTokenProvider
  CheckoutMcpTools ..> RailsApi : RestClient
```

| Class | Responsibility | Pattern |
| --- | --- | --- |
| `ServiceTokenFilter` | Separate tokens for `/internal/**` and `/mcp`, compared in constant time | Filter chain |
| `ProviderExecutionService` | Transactional execute-or-replay keyed by `payment_attempt_id`; a different provider on replay raises a conflict | Service, idempotent receiver |
| `ProviderProfile` | Per-provider success probability, fee and latency | Value object |
| `ProviderExecution` | Immutable record of one execution; unique per attempt | Entity |
| `ApiExceptionHandler` | Maps exceptions to 400, 409 and 422 | Controller advice |
| `RailsTokenProvider` | OAuth 2.0 client-credentials token for calling Rails, cached and refreshed 30s before expiry; fails closed | Cache / adapter |
| `CheckoutMcpTools` | Exposes Rails operations as MCP tools; writes nothing itself; sends a bearer token, with connect and read timeouts | Facade / adapter |

## 3. ML service

| Module | Responsibility |
| --- | --- |
| `app.py` | `/score`, `/outcomes`, `/train`. Outcomes are deduplicated by `attempt_id` in memory under a lock. `/outcomes` and `/train` require `ML_SERVICE_TOKEN`. |
| `features.py` | Single `feature_frame`, shared by training and serving. |
| `training.py` | Fits a candidate, compares it with the serving model on a holdout, and promotes it only if it is no worse. The new model gets a timestamped version and is written atomically. |
| `data.py` / `models.py` / `evaluation.py` | Synthetic data, candidate models, and chronological splits and metrics. |

Selection probabilities are logged per decision (0.90 for the best provider, 0.10 split across the others), and training weights observed rows by `1 / propensity`.

## 4. State machine: `PaymentAttempt.status`

```mermaid
stateDiagram-v2
  [*] --> pending : attempt created with provider already stored
  pending --> succeeded : Java result
  pending --> declined : Java result
  pending --> failed : Java 4xx, terminal
  pending --> unknown : timeout, 5xx, 401, 403, 408 or 429
  unknown --> succeeded : replay resumes
  unknown --> declined : replay resumes
  unknown --> failed : replay gets 4xx
```

- `succeeded`, `declined` and `failed` are final; a replay returns them without calling Java again.
- `pending` and `unknown` are re-driven on replay, using the stored provider and the same attempt id. This is safe because Java is idempotent per attempt.
- `unknown` is never guessed to be success or failure. An outcome is sent to ML only for `succeeded` or `declined`.
- The model does not reject illegal transitions. The rules live in `CheckoutService#execute` and `#resume`.

## 5. Checkout sequence

1. `CheckoutController` checks the `Idempotency-Key` header (GraphQL `createCheckout` passes the key as an input field) and passes the params to `CheckoutService`.
2. `find_attempt`. If a row exists, `validate_replay!` runs (same payload, else `IdempotencyConflictError`), then `resume` for `pending` or `unknown`.
3. Otherwise `ProviderRouter#choose` runs (ML scores, or the rules fallback) and `create_attempt!` inserts the row with `provider_key` and `routing_decision` already set.
4. A concurrent insert with the same key raises `RecordNotUnique`, which is handled as a replay.
5. `execute` calls Java with the stored provider.
6. Java returns the existing execution with `replayed: true`, or inserts a new one in one transaction.
7. Rails records the status. `enqueue_outcome` runs after that, and a failure to enqueue is logged and does not fail the request.
8. `RoutingOutcomeJob` posts the outcome to ML, which ignores duplicates.

## 6. Data model

| Table | Owner | Key constraint |
| --- | --- | --- |
| `payment_attempts` | Rails | Unique `(merchant_id, idempotency_key)` |
| `provider_executions` | Java (Flyway) | Unique `payment_attempt_id` |

The two services share a database but each writes only its own table. They are joined by attempt id with no foreign key.

## 7. SOLID summary

| Principle | Status | Evidence |
| --- | --- | --- |
| Single responsibility | Mostly | Small focused classes. `CheckoutService` is the exception: it validates, persists, executes and enqueues. |
| Open/closed | Weak | Adding a provider means editing three lists: Rails `PROVIDERS`, Java `ProviderProfile` list, ML `data.py`. |
| Liskov | Not exercised | The one hierarchy, `ProviderRejectedError < ProviderExecutionError`, is substitutable. |
| Interface segregation | Fine | Small interfaces such as the repository. |
| Policy sharing | Good | `AuthContext` is the single place for role and merchant visibility; REST and GraphQL both use it. |
| Dependency inversion | Good in Java, weak in Rails | Java injects its repository and config. Rails calls `ProviderRouter.new` and `ProviderExecutionClient.new` directly. |

## 8. Security model

| Endpoint | Caller | Check |
| --- | --- | --- |
| REST `POST /checkout`, GraphQL `createCheckout` | Public | Idempotency, validation (amount 1 to 100,000,000 cents, key at most 255 characters), no sensitive data in responses beyond the public receipt |
| REST attempt list/detail, GraphQL `paymentAttempts`/`paymentAttempt` | Merchant, ops | Bearer JWT verified by `JwtVerifier` (RS256 only, issuer, audience, expiry; `alg: none` and HS256 rejected). `AuthContext` gives `ops` all attempts and `merchant` only its `merchant_id`. 401 / 403 / 503 |
| Java `/internal/**` | Rails | `X-Service-Token`, constant-time compare, no default token |
| Java `/mcp` | AI client | `X-Mcp-Service-Token`, separate from the execution token, not on the public ingress |
| MCP to Rails | Java | OAuth client-credentials token (`ops`), cached, fails closed |
| ML `/outcomes`, `/train` | Rails worker | `X-Service-Token`, fails closed when unset |

The merchant view token lives in browser memory only. The local Keycloak realm sets `merchant_id` as a fixed claim (`demo`) on the web client; a real deployment should map it from a user attribute.

## 9. Known weak spots

- **Provider list is duplicated in three places** (Rails, Java, ML), so it can drift. A single shared source would fix open/closed.
- **Hard-wired collaborators in Rails.** Tests need a custom `stub_any_instance`. Constructor injection with defaults would remove it.
- **No enforced state transitions** on `PaymentAttempt`.
- **No outbox and no sweeper.** Enqueueing after commit is best effort, and an attempt that is never replayed stays `pending` or `unknown`.
- **Java 4xx classification** treats every 4xx except 401, 403, 408 and 429 as terminal, so a provider-side 409 from a legitimate race would also end as `failed`.
- **Browser token is not refreshed silently**; after it expires the merchant view asks you to sign in again.
- **Retrain gate is modest.** The holdout still includes simulator data, and the 0.002 tolerance is a fixed constant.
- **End-to-end tests are written but not yet part of any CI run**, and they don't cover live retraining or the ML outcome path.
