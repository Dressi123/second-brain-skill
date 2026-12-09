import { expect, test } from 'claude-code/testing'

import type { VaultSnapshot } from '../types'
import { bandSvg, esc, heroSvg, summarize } from './desktop'

const base: VaultSnapshot = {
  vault: '/Users/x/MyVault',
  helpers: '/h',
  inbox: [],
  hub: null,
  hubSessions: [],
  drafts: [],
  hooks: [{ name: 'stop', last: '2026-10-08T12:00' }],
  dashboardStale: false,
}

test('a calm vault reads as calm', () => {
  expect(summarize(base).mood).toBe('calm')
  expect(summarize(base).headline).toBe('All quiet in the vault')
})

test('a stuck draft outranks inbox work for the mood, inbox leads the headline', () => {
  const s = { ...base, inbox: [{ title: 't', file: 'f.md', uri: 'u' }], drafts: [{ sid: 'a', state: 'crashed', note: '', path: 'p' }] }
  expect(summarize(s).mood).toBe('broken')
  expect(summarize(s).headline).toBe('1 note awaits triage')
})

test('svg text is escaped', () => {
  expect(esc('<a & "b">')).toBe('&lt;a &amp; &quot;b&quot;&gt;')
  const svg = heroSvg({ ...base, hub: 'r&d <x>' })
  expect(svg).toContain('r&amp;d &lt;x&gt;')
  expect(svg).not.toContain('r&d <x>')
})

test('hero and band are single svg documents within the Svg bound', () => {
  const hero = heroSvg(base)
  expect(hero.startsWith('<svg')).toBe(true)
  expect(hero.length).toBeLessThan(131072)
  const band = bandSvg({ ...base, dashboardStale: true })
  expect(band.alt).toContain('dashboard stale')
  expect(band.width).toBeGreaterThan(100)
})
