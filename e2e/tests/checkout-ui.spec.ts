import { expect, test, type Page } from '@playwright/test'
import { API, checkoutBody, uniqueKey } from './env'

async function signIn(page: Page, username: string) {
  await page.getByRole('button', { name: 'Merchant sign in' }).click()
  await page.locator('#username').fill(username)
  await page.locator('#password').fill(username) // local realm: password equals username
  await page.locator('#kc-login').click()
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeVisible()
}

test.describe('checkout UI', () => {
  test('a shopper can pay without signing in and sees a final result', async ({ page }) => {
    await page.goto('/')
    await expect(page.getByText('SIMULATED PAYMENTS')).toBeVisible()
    await page.getByRole('button', { name: /^Pay/ }).click()
    await expect(page.getByText(/Payment (approved|declined)/)).toBeVisible()
    await expect(page.getByText(/Attempt #\d+ · (northstar|bluebank)/)).toBeVisible()
  })

  test('the merchant view asks for sign in, then shows attempts', async ({ page, request }) => {
    const created = await request.post(`${API}/api/v1/checkout`, {
      headers: { 'Idempotency-Key': uniqueKey('ui') },
      data: checkoutBody(),
    })
    const { id } = await created.json()

    await page.goto('/')
    await expect(page.getByText('Sign in as a merchant to see recent payment attempts.')).toBeVisible()
    await signIn(page, 'merchant')
    await expect(page.getByRole('cell', { name: `#${id}`, exact: true })).toBeVisible()
  })

  test('an ops user can sign in and see the attempts list', async ({ page }) => {
    await page.goto('/')
    await signIn(page, 'ops')
    await expect(page.getByRole('table')).toBeVisible()
  })

  test('signing out hides the merchant data again', async ({ page }) => {
    await page.goto('/')
    await signIn(page, 'merchant')
    await page.getByRole('button', { name: 'Sign out' }).click()
    await expect(page.getByRole('button', { name: 'Merchant sign in' })).toBeVisible()
    await expect(page.getByText('Sign in as a merchant to see recent payment attempts.')).toBeVisible()
  })
})
