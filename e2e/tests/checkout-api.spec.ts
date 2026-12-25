import { expect, test } from '@playwright/test'
import { API, checkoutBody, uniqueKey } from './env'

test.describe('checkout over REST and GraphQL', () => {
  test('is idempotent: the same key replays the same attempt, a changed request conflicts', async ({ request }) => {
    const key = uniqueKey('rest')
    const headers = { 'Idempotency-Key': key }

    const first = await request.post(`${API}/api/v1/checkout`, { headers, data: checkoutBody() })
    expect(first.status()).toBe(200)
    const attempt = await first.json()
    expect(['succeeded', 'declined']).toContain(attempt.status)
    expect(attempt.provider).toBeTruthy()
    expect(attempt.routing_decision).toBeTruthy()

    const replay = await request.post(`${API}/api/v1/checkout`, { headers, data: checkoutBody() })
    expect((await replay.json()).id).toBe(attempt.id)

    const conflict = await request.post(`${API}/api/v1/checkout`, { headers, data: checkoutBody(9999) })
    expect(conflict.status()).toBe(409)
  })

  test('rejects a missing idempotency key and invalid input', async ({ request }) => {
    expect((await request.post(`${API}/api/v1/checkout`, { data: checkoutBody() })).status()).toBe(400)
    const bad = await request.post(`${API}/api/v1/checkout`, {
      headers: { 'Idempotency-Key': uniqueKey('bad') },
      data: { checkout: { ...checkoutBody().checkout, currency: 'EUR' } },
    })
    expect(bad.status()).toBe(422)
  })

  test('attempt endpoints require a bearer token', async ({ request }) => {
    expect((await request.get(`${API}/api/v1/payment_attempts`)).status()).toBe(401)
    expect((await request.get(`${API}/api/v1/payment_attempts`, { headers: { Authorization: 'Bearer nope' } })).status()).toBe(401)
  })

  test('GraphQL createCheckout replays idempotently and returns typed errors', async ({ request }) => {
    const mutation = `mutation($input: CheckoutInput!) { createCheckout(input: $input) { __typename
      ... on CheckoutReceipt { id status } ... on IdempotencyConflict { message } ... on InvalidCheckout { message } } }`
    const run = async (input: Record<string, unknown>) => {
      const response = await request.post(`${API}/api/v1/graphql`, { data: { query: mutation, variables: { input } } })
      expect(response.status()).toBe(200)
      return (await response.json()).data.createCheckout
    }
    const input = { idempotencyKey: uniqueKey('gql'), amountCents: 5000, currency: 'USD' }

    const first = await run(input)
    expect(first.__typename).toBe('CheckoutReceipt')
    expect((await run(input)).id).toBe(first.id)
    expect((await run({ ...input, amountCents: 7000 })).__typename).toBe('IdempotencyConflict')
    expect((await run({ ...input, idempotencyKey: uniqueKey('gql'), currency: 'EUR' })).__typename).toBe('InvalidCheckout')
  })

  test('GraphQL queries need a token', async ({ request }) => {
    const response = await request.post(`${API}/api/v1/graphql`, { data: { query: '{ paymentAttempts(first: 1) { nodes { id } } }' } })
    expect((await response.json()).errors[0].extensions.code).toBe('UNAUTHENTICATED')
  })
})
