# Problem and Scope

## Problem statement

A merchant has multiple payment providers, but provider performance varies by transaction context. A fixed routing rule can send a payment to a provider that is more likely to decline, slower, or more expensive for that transaction. The project explores whether outcome-based routing can improve the balance between payment success, cost, and latency.

## Product goal

Complete a checkout through an eligible simulated provider while maximizing expected payment success subject to configurable cost and latency constraints. The project demonstrates the decision flow; synthetic results are for learning and evaluation only.

## Actors

- **Customer:** submits an order and receives a clear payment result.
- **Merchant operator:** signs in to inspect their own attempts, chosen providers, and failures. An **ops** user can see every merchant.
- **AI client:** reads attempts and creates simulated checkouts through bounded MCP tools.
- **System:** routes attempts, records outcomes, and updates its routing model.

## Core functional requirements

1. Create an order and accept a test payment token.
2. Create payment attempts idempotently so a repeated request does not create another charge attempt.
3. Choose an eligible provider using model scores, with a deterministic fallback.
4. Simulate approval, decline, and timeout outcomes.
5. Preserve a decision record: candidate providers, score inputs/version, selected provider, and outcome.
6. Show checkout status and an operations view of payment attempts, restricted to authenticated merchants and operators.
7. Process outcome events and refresh the model asynchronously, promoting a new model only if it is no worse than the current one.
8. Resolve ambiguous outcomes: a timed-out attempt is `unknown`, never a guessed decline, and replaying the same idempotency key re-checks it.
9. Offer REST and GraphQL interfaces over the same checkout and attempt services, plus MCP tools for AI clients.

## Initial success measures

- Checkout requests return a result within a defined latency budget, including when model scoring times out.
- Repeating an idempotent request creates no extra payment attempt.
- Every attempt has a traceable routing decision and, once resolved, a final simulated outcome (`succeeded`, `declined`, or `failed`); an unresolved `unknown` attempt can be re-driven safely.
- Attempt data is visible only to authenticated callers, and a merchant sees only their own attempts.
- Evaluation compares the learned policy with a fixed-provider baseline on held-out synthetic data. Report success rate, average simulated fee, and latency; do not present synthetic results as real-world impact.

## Explicit assumptions

- The providers are simulators, not payment processors.
- The first model is a learning exercise using synthetic data; generated correlations may not represent real processor behavior.
- Checkout scoring is bounded and may be bypassed. Model training and refresh happen in background work.
