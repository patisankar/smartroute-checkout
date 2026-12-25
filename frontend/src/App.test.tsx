import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import App from './App'

vi.mock('./auth', () => ({
  authEnabled: false,
  restoreSession: async () => null,
  signIn: vi.fn(),
  signOut: vi.fn(),
}))

type Reply = { status: number; body: Record<string, unknown> }

let uuidCounter = 0
let replies: Reply[]
let keysSent: string[]

beforeEach(() => {
  uuidCounter = 0
  keysSent = []
  vi.stubGlobal('crypto', { randomUUID: () => `key-${++uuidCounter}` })
  vi.stubGlobal('fetch', vi.fn(async (_url: string, init?: RequestInit) => {
    keysSent.push((init?.headers as Record<string, string>)['Idempotency-Key'])
    const reply = replies.shift()!
    return { ok: reply.status < 400, status: reply.status, json: async () => reply.body }
  }))
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})

async function pay() {
  fireEvent.click(screen.getByRole('button', { name: /^Pay/ }))
  await waitFor(() => expect(screen.getByRole('button', { name: /^Pay/ })).not.toBeDisabled())
}

describe('checkout idempotency key', () => {
  it('rotates the key after a final outcome so the next order is a new attempt', async () => {
    replies = [
      { status: 200, body: { id: 1, status: 'succeeded' } },
      { status: 200, body: { id: 2, status: 'succeeded' } },
    ]
    render(<App />)
    await pay()
    await pay()
    expect(keysSent).toEqual(['key-1', 'key-2'])
  })

  it.each(['unknown', 'pending'])('keeps the same key after a %s result so a retry replays the attempt', async status => {
    replies = [
      { status: status === 'pending' ? 202 : 200, body: { id: 1, status } },
      { status: 200, body: { id: 1, status: 'succeeded' } },
      { status: 200, body: { id: 2, status: 'succeeded' } },
    ]
    render(<App />)
    await pay()
    expect(screen.getByText('Payment processing')).toBeTruthy()
    await pay()
    await pay()
    expect(keysSent).toEqual(['key-1', 'key-1', 'key-2'])
  })

  it('keeps the same key after a network failure', async () => {
    vi.mocked(fetch).mockRejectedValueOnce(new TypeError('network down'))
    replies = [{ status: 200, body: { id: 1, status: 'succeeded' } }]
    render(<App />)
    await pay()
    expect(screen.getByText('network down')).toBeTruthy()
    await pay()
    expect(keysSent).toEqual(['key-1']) // the failed call threw before recording; the retry reuses key-1
  })

  it('shows a clear message for a terminal failure and starts a new key', async () => {
    replies = [
      { status: 200, body: { id: 1, status: 'failed' } },
      { status: 200, body: { id: 2, status: 'succeeded' } },
    ]
    render(<App />)
    await pay()
    expect(screen.getByText('Payment could not be processed')).toBeTruthy()
    await pay()
    expect(keysSent).toEqual(['key-1', 'key-2'])
  })

  it('does not rotate the key when the API rejects the request', async () => {
    replies = [
      { status: 409, body: { error: 'Idempotency-Key was already used with a different checkout request' } },
      { status: 200, body: { id: 1, status: 'succeeded' } },
    ]
    render(<App />)
    await pay()
    expect(screen.getByText(/already used/)).toBeTruthy()
    await pay()
    expect(keysSent).toEqual(['key-1', 'key-1'])
  })
})
