/** Statuses after which a checkout is finished and the next order needs a new idempotency key. */
const FINAL_STATUSES = ['succeeded', 'declined', 'failed'] as const

export function isFinalStatus(status: unknown): boolean {
  return typeof status === 'string' && (FINAL_STATUSES as readonly string[]).includes(status)
}
