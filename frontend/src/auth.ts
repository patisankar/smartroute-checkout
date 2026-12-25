import { InMemoryWebStorage, UserManager, WebStorageStateStore, type User } from 'oidc-client-ts'

const authority = import.meta.env.VITE_OIDC_AUTHORITY as string | undefined
const clientId = import.meta.env.VITE_OIDC_CLIENT_ID as string | undefined

export const authEnabled = Boolean(authority && clientId)

// Authorization-code flow with PKCE. Tokens are kept in memory only (never localStorage),
// so a page reload signs in again silently through the provider's SSO session.
// Only the short-lived redirect state lives in sessionStorage.
const manager = authEnabled
  ? new UserManager({
      authority: authority!,
      client_id: clientId!,
      redirect_uri: window.location.origin + '/',
      post_logout_redirect_uri: window.location.origin + '/',
      response_type: 'code',
      scope: 'openid profile',
      userStore: new WebStorageStateStore({ store: new InMemoryWebStorage() }),
      stateStore: new WebStorageStateStore({ store: window.sessionStorage }),
    })
  : null

let restoring: Promise<User | null> | null = null

/**
 * Completes a sign-in redirect if the URL carries an authorization response, otherwise returns
 * the in-memory user. Memoized: React StrictMode runs effects twice in development, and an
 * authorization code can only be redeemed once.
 */
export function restoreSession(): Promise<User | null> {
  if (!manager) return Promise.resolve(null)
  restoring ??= (async () => {
    const params = new URLSearchParams(window.location.search)
    if (params.has('error')) {
      window.history.replaceState({}, document.title, window.location.pathname)
      return null
    }
    if (params.has('code') && params.has('state')) {
      const user = await manager.signinCallback()
      window.history.replaceState({}, document.title, window.location.pathname)
      return user ?? null
    }
    return manager.getUser()
  })()
  return restoring
}

export const signIn = () => manager?.signinRedirect()
export const signOut = () => manager?.signoutRedirect()
