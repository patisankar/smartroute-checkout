import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js'
import { expect, test } from '@playwright/test'
import { JAVA, MCP_TOKEN, uniqueKey } from './env'

// Plays the role of an AI client: connects to the Spring AI MCP server and calls its tools.
// Reading attempts back also proves Java can get an OAuth client-credentials token and Rails accepts it.
async function connect(token: string) {
  const transport = new StreamableHTTPClientTransport(new URL(`${JAVA}/mcp`), {
    requestInit: { headers: { 'X-Mcp-Service-Token': token } },
  })
  const client = new Client({ name: 'e2e-ai-client', version: '1.0.0' })
  await client.connect(transport)
  return client
}

const text = (result: unknown): string =>
  ((result as { content: { type: string; text: string }[] }).content[0]).text

test.describe('MCP tools (AI client flow)', () => {
  test('rejects a client without the MCP token', async () => {
    await expect(connect('wrong-token')).rejects.toThrow()
  })

  test('lists the tools, creates a checkout idempotently, and reads it back', async () => {
    const client = await connect(MCP_TOKEN)
    try {
      const { tools } = await client.listTools()
      expect(tools.map(tool => tool.name).sort()).toEqual(
        ['create_simulated_checkout', 'get_payment_attempt', 'list_recent_payment_attempts'])

      const args = {
        amountCents: 4999, currency: 'USD', country: 'US', merchantCategory: 'retail',
        paymentMethod: 'card', channel: 'web', idempotencyKey: uniqueKey('mcp'),
      }
      const created = JSON.parse(text(await client.callTool({ name: 'create_simulated_checkout', arguments: args })))
      expect(['succeeded', 'declined']).toContain(created.status)

      const replay = JSON.parse(text(await client.callTool({ name: 'create_simulated_checkout', arguments: args })))
      expect(replay.id).toBe(created.id)

      const fetched = JSON.parse(text(await client.callTool({ name: 'get_payment_attempt', arguments: { attemptId: created.id } })))
      expect(fetched.id).toBe(created.id)
      expect(fetched.routing_decision).toBeTruthy()

      const recent = text(await client.callTool({ name: 'list_recent_payment_attempts', arguments: {} }))
      expect(JSON.parse(recent).map((attempt: { id: number }) => attempt.id)).toContain(created.id)
    } finally {
      await client.close()
    }
  })

  test('validates tool input without calling Rails', async () => {
    const client = await connect(MCP_TOKEN)
    try {
      const result = await client.callTool({ name: 'get_payment_attempt', arguments: { attemptId: 0 } })
      expect(text(result)).toContain('Invalid input')
    } finally {
      await client.close()
    }
  })
})
