import { useEffect, useRef, useState } from 'react'
import { authEnabled, restoreSession, signIn, signOut } from './auth'

type Attempt = {
  id: number
  status: string
  amount_cents: number
  currency: string
  provider?: string
  routing_reason?: string
  latency_ms?: number
  created_at?: string
}

const API = import.meta.env.VITE_API_URL ?? 'http://localhost:3000'

export default function App() {
  const [amount, setAmount] = useState('49.99')
  const [currency, setCurrency] = useState('USD')
  const [country, setCountry] = useState('US')
  const [merchantCategory, setMerchantCategory] = useState('retail')
  const [paymentMethod, setPaymentMethod] = useState('card')
  const [channel, setChannel] = useState('web')
  const [attempt, setAttempt] = useState<Attempt | null>(null)
  const [attempts, setAttempts] = useState<Attempt[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [idempotencyKey, setIdempotencyKey] = useState(() => crypto.randomUUID())
  const keyRef = useRef(idempotencyKey)
  const [accessToken, setAccessToken] = useState<string | null>(null)
  const [authReady, setAuthReady] = useState(!authEnabled)

  useEffect(() => { keyRef.current = idempotencyKey }, [idempotencyKey])

  async function refreshAttempts(token: string | null = accessToken) {
    if (!token) { setAttempts([]); return }
    try {
      const response = await fetch(`${API}/api/v1/payment_attempts`, { headers: { Authorization: `Bearer ${token}` } })
      if (response.status === 401) { setAccessToken(null); setAttempts([]); return }
      if (response.ok) setAttempts(await response.json())
    } catch {
      // The checkout remains usable when the operations list is unavailable.
    }
  }

  useEffect(() => {
    restoreSession()
      .then(user => {
        const token = user && !user.expired ? user.access_token : null
        setAccessToken(token)
        void refreshAttempts(token)
      })
      .catch(() => setError('Sign-in could not be completed. Checkout still works; try signing in again.'))
      .finally(() => setAuthReady(true))
  }, [])

  async function submitCheckout(event: React.FormEvent) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const response = await fetch(`${API}/api/v1/checkout`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'Idempotency-Key': keyRef.current },
        body: JSON.stringify({ checkout: {
          amount_cents: Math.round(Number(amount) * 100), currency, country,
          merchant_category: merchantCategory, payment_method: paymentMethod, channel,
        } }),
      })
      const body = await response.json().catch(() => ({}))
      if (!response.ok && response.status !== 202) throw new Error(body.error ?? body.detail ?? 'Checkout failed')
      setAttempt(body)
      // Only a final outcome ends this checkout. For pending/unknown keep the key so
      // pressing Pay again replays the same attempt instead of creating a duplicate.
      if (body.status === 'succeeded' || body.status === 'declined' || body.status === 'failed') {
        const nextKey = crypto.randomUUID()
        keyRef.current = nextKey
        setIdempotencyKey(nextKey)
      }
      void refreshAttempts()
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Could not reach checkout API. Retry to reuse the same idempotency key.')
    } finally {
      setBusy(false)
    }
  }

  return <main className="shell">
    <header className="topbar"><div className="brand"><span className="brand-mark">S</span><span>SmartRoute Checkout</span></div><span className="environment">SIMULATED PAYMENTS</span>{authEnabled && authReady && (accessToken ? <button className="refresh" onClick={() => void signOut()}>Sign out</button> : <button className="refresh" onClick={() => void signIn()}>Merchant sign in</button>)}</header>
    <section className="intro"><p className="eyebrow">PAYMENT ROUTING DEMO</p><h1>A better route to <em>paid.</em></h1><p className="lede">A checkout flow that ranks simulated payment providers, records every decision, and learns from outcomes in the background.</p></section>
    <div className="layout">
      <section className="panel checkout-panel">
        <div className="panel-heading"><div><p className="eyebrow">SECURE CHECKOUT</p><h2>Complete your order</h2></div><span className="step">01 / 01</span></div>
        <div className="order-line"><div className="product-icon">✦</div><div><strong>Everyday carry set</strong><span>Demo product · one time</span></div><strong>${Number(amount || 0).toFixed(2)}</strong></div>
        <form onSubmit={submitCheckout}>
          <label>Order amount<input inputMode="decimal" value={amount} onChange={e => setAmount(e.target.value)} required /></label>
          <div className="fields"><label>Currency<select value={currency} onChange={e => setCurrency(e.target.value)}><option>USD</option><option>CAD</option><option>GBP</option></select></label><label>Country<select value={country} onChange={e => setCountry(e.target.value)}><option>US</option><option>CA</option><option>GB</option></select></label></div>
          <div className="fields context-fields">
            <label>Merchant category<select value={merchantCategory} onChange={e => setMerchantCategory(e.target.value)}><option value="retail">Retail</option><option value="travel">Travel</option><option value="digital_goods">Digital goods</option><option value="subscription">Subscription</option></select></label>
            <label>Payment method<select value={paymentMethod} onChange={e => setPaymentMethod(e.target.value)}><option value="card">Card</option><option value="wallet">Wallet</option></select></label>
            <label>Channel<select value={channel} onChange={e => setChannel(e.target.value)}><option value="web">Web</option><option value="mobile">Mobile</option></select></label>
          </div>
          <div className="test-token"><span className="test-icon">✓</span><div><strong>Test payment method</strong><span>No card details are collected. Provider responses are simulated.</span></div><span className="last-four">TEST</span></div>
          <button className="pay-button" disabled={busy}>{busy ? 'Routing payment…' : `Pay $${Number(amount || 0).toFixed(2)}`}<span>→</span></button>
          {error && <p className="error">{error}</p>}
        </form>
        {attempt && <div className={`result ${attempt.status}`}><strong>{attempt.status === 'succeeded' ? 'Payment approved' : attempt.status === 'declined' ? 'Payment declined' : attempt.status === 'failed' ? 'Payment could not be processed' : 'Payment processing'}</strong><span>Attempt #{attempt.id} · {attempt.provider ?? 'route pending'} · {attempt.routing_reason ?? 'decision recorded'}</span></div>}
        <p className="fineprint">Demo environment · no real money moves</p>
      </section>
      <aside className="panel routing-panel"><div className="panel-heading"><div><p className="eyebrow">DECISION ENGINE</p><h2>How routing works</h2></div><span className="pulse" /></div>
        <div className="route-step"><span className="number">1</span><div><strong>Check eligibility</strong><p>Rails filters unavailable providers and applies merchant rules.</p></div></div>
        <div className="route-step"><span className="number">2</span><div><strong>Score the options</strong><p>ML ranks providers by predicted success. A rules fallback keeps checkout moving.</p></div></div>
        <div className="route-step"><span className="number">3</span><div><strong>Learn from outcomes</strong><p>Background jobs record simulated results for model refresh.</p></div></div>
        <div className="provider-list"><div><span className="provider-dot blue" />Northstar <span>2.80% · ~170ms</span></div><div><span className="provider-dot green" />Bluebank <span>2.40% · ~240ms</span></div></div>
      </aside>
    </div>
    <section className="panel activity"><div className="panel-heading"><div><p className="eyebrow">MERCHANT VIEW</p><h2>Recent payment attempts</h2></div><button className="refresh" onClick={() => void refreshAttempts()}>Refresh ↻</button></div>
      {!accessToken ? <div className="empty">{authEnabled ? 'Sign in as a merchant to see recent payment attempts.' : 'Authentication is not configured for this build.'}</div> : attempts.length === 0 ? <div className="empty">Complete a checkout to see routing decisions here.</div> : <div className="table-wrap"><table><thead><tr><th>Attempt</th><th>Provider</th><th>Amount</th><th>Latency</th><th>Status</th></tr></thead><tbody>{attempts.map(item => <tr key={item.id}><td>#{item.id}</td><td>{item.provider ?? '—'}</td><td>{item.currency} {(item.amount_cents / 100).toFixed(2)}</td><td>{item.latency_ms ? `${item.latency_ms} ms` : '—'}</td><td><span className={`badge ${item.status}`}>{item.status}</span></td></tr>)}</tbody></table></div>}
    </section>
    <footer>SMART CHECKOUT <span>Built for payment systems learning · synthetic data only</span></footer>
  </main>
}
