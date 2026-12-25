import { describe, expect, it } from 'vitest'
import { isFinalStatus } from './checkout'

describe('isFinalStatus', () => {
  it.each(['succeeded', 'declined', 'failed'])('%s ends the checkout', status => {
    expect(isFinalStatus(status)).toBe(true)
  })

  it.each(['pending', 'unknown', '', undefined, null, 42])('%s keeps the idempotency key', status => {
    expect(isFinalStatus(status)).toBe(false)
  })
})
