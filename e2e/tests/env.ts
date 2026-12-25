export const API = process.env.E2E_API_URL ?? 'http://localhost:3000'
export const JAVA = process.env.E2E_JAVA_URL ?? 'http://localhost:8081'
export const MCP_TOKEN = process.env.MCP_SERVICE_TOKEN ?? 'local-mcp-token' // local Compose value only

export const uniqueKey = (prefix: string) => `${prefix}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`

export const checkoutBody = (amountCents = 4999) => ({
  checkout: { amount_cents: amountCents, currency: 'USD', country: 'US', merchant_category: 'retail', payment_method: 'card', channel: 'web' },
})

export const FINAL = ['succeeded', 'declined', 'failed']
