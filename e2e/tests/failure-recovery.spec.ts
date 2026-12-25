import { execSync } from 'node:child_process'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { expect, test } from '@playwright/test'
import { API, checkoutBody, FINAL, JAVA, uniqueKey } from './env'

// Stops and restarts the Java execution container, so it is opt-in: `npm run test:chaos`.
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const compose = (command: string) => execSync(`docker compose ${command}`, { cwd: ROOT, stdio: 'pipe' })

test.describe('failure recovery', () => {
  test.skip(!process.env.E2E_CHAOS, 'set E2E_CHAOS=1 to run (restarts the java-execution container)')
  test.setTimeout(180_000)

  test.afterAll(() => { compose('start java-execution') })

  test('a checkout during a Java outage is unknown, and a replay resolves it', async ({ request }) => {
    const headers = { 'Idempotency-Key': uniqueKey('chaos') }
    compose('stop java-execution')

    const during = await request.post(`${API}/api/v1/checkout`, { headers, data: checkoutBody() })
    expect(during.status()).toBe(200)
    const unresolved = await during.json()
    expect(unresolved.status).toBe('unknown')
    expect(unresolved.provider).toBeTruthy() // the routing decision was stored before the provider call

    compose('start java-execution')
    await expect.poll(async () => {
      try { return (await request.get(`${JAVA}/actuator/health`)).status() } catch { return 0 }
    }, { timeout: 120_000, intervals: [2_000] }).toBe(200)

    const replay = await (await request.post(`${API}/api/v1/checkout`, { headers, data: checkoutBody() })).json()
    expect(replay.id).toBe(unresolved.id)
    expect(replay.provider).toBe(unresolved.provider)
    expect(FINAL).toContain(replay.status)
    expect(replay.status).not.toBe('failed')
  })
})
