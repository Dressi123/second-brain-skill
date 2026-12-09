// SVG drawings for the surfaces that draw `Svg` (desktop, VS Code, mobile).
// The terminal keeps its text layout; these are pure string builders, so they
// are tested without an engine.
//
// The look: a dark ink card, a serif headline (the macOS book faces, since an
// SVG drawn as an image cannot load web fonts), monospace small caps for labels,
// and one glow whose color says how the vault is doing.

import type { VaultSnapshot } from '../types'

export const INK = '#E8E2D0'
export const SLATE = '#6B7785'
export const AMBER = '#F0B454'
export const CORAL = '#F2777A'
export const MINT = '#7FD6AE'
// Behind the band's pills, so their light text reads on a light theme too.
export const PANEL = '#171A20'

export type Palette = { INK: string; SLATE: string; AMBER: string; CORAL: string; MINT: string }
/** Fixed hex: the terminal pane, and everything drawn inside the dark SVGs. */
export const HEX: Palette = { INK, SLATE, AMBER, CORAL, MINT }
/** Theme keys: native-control surfaces, so the pane follows the app's light or dark theme. */
export const THEMED: Palette = { INK: 'text', SLATE: 'inactive', AMBER: 'warning', CORAL: 'error', MINT: 'success' }

const SERIF = "'Iowan Old Style', 'New York', Charter, Georgia, serif"
const MONO = "'SF Mono', ui-monospace, Menlo, monospace"

export const esc = (s: string): string =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')

const isStuck = (state: string) => state !== 'active' && state !== 'finalizing'

export type Mood = 'calm' | 'busy' | 'broken'

export function summarize(s: VaultSnapshot): {
  mood: Mood
  headline: string
  todo: number
  stuck: number
  hooksOk: number
} {
  const todo = s.inbox.length
  const stuck = s.drafts.filter(d => isStuck(d.state)).length
  const hooksOk = s.hooks.filter(h => h.last !== null).length
  const mood: Mood = stuck > 0 ? 'broken' : todo > 0 || s.dashboardStale ? 'busy' : 'calm'
  const headline =
    todo > 0
      ? `${todo} note${todo > 1 ? 's' : ''} await${todo > 1 ? '' : 's'} triage`
      : stuck > 0
        ? `${stuck} draft${stuck > 1 ? 's' : ''} need${stuck > 1 ? '' : 's'} saving`
        : s.dashboardStale
          ? 'The dashboard is behind'
          : 'All quiet in the vault'

  return { mood, headline, todo, stuck, hooksOk }
}

const moodColor = (m: Mood) => (m === 'broken' ? CORAL : m === 'busy' ? AMBER : MINT)

/** The pane's header: a headline, the hub line and four stat tiles, laid out `W` pixels wide. */
export function heroSvg(s: VaultSnapshot, W = 640): string {
  const { mood, headline, todo, stuck, hooksOk } = summarize(s)
  const glow = moodColor(mood)
  const vaultName = s.vault.split('/').filter(Boolean).pop() ?? 'vault'
  const tiles: { label: string; value: string; color: string; tip: string }[] = [
    { label: 'INBOX', value: String(todo), color: todo > 0 ? AMBER : MINT, tip: todo > 0 ? 'Captures waiting in Inbox/' : 'Inbox is empty' },
    {
      label: 'DRAFTS',
      value: stuck > 0 ? `${stuck} stuck` : 'clean',
      color: stuck > 0 ? CORAL : MINT,
      tip: `${s.drafts.length} session draft${s.drafts.length === 1 ? '' : 's'}`,
    },
    {
      label: 'DASHBOARD',
      value: s.dashboardStale ? 'stale' : 'current',
      color: s.dashboardStale ? AMBER : MINT,
      tip: 'brain-status.html',
    },
    {
      label: 'HOOKS',
      value: `${hooksOk}/${s.hooks.length}`,
      color: hooksOk === s.hooks.length ? MINT : AMBER,
      tip: s.hooks.map(h => `${h.name}: ${h.last ?? 'never observed'}`).join('\n'),
    },
  ]
  const tileW = (W - 48 - 3 * 12) / 4
  const tileSvg = tiles
    .map((t, i) => {
      const x = 24 + i * (tileW + 12)

      return `<g class="tile" style="animation-delay:${120 + i * 70}ms">
  <title>${esc(t.tip)}</title>
  <rect x="${x}" y="122" width="${tileW}" height="62" rx="10" fill="#FFFFFF" fill-opacity="0.035" stroke="${t.color}" stroke-opacity="0.28"/>
  <rect x="${x}" y="122" width="3" height="62" rx="1.5" fill="${t.color}" fill-opacity="0.85"/>
  <text x="${x + 16}" y="143" font-family="${MONO}" font-size="9.5" letter-spacing="1.6" fill="${SLATE}">${t.label}</text>
  <text x="${x + 16}" y="171" font-family="${SERIF}" font-size="22" fill="${t.color}">${esc(t.value)}</text>
</g>`
    })
    .join('\n')

  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="204" viewBox="0 0 ${W} 204">
<style>
  .tile { animation: rise 520ms cubic-bezier(.2,.7,.2,1) backwards; }
  .tile:hover rect:first-of-type { fill-opacity: 0.07; }
  .head { animation: rise 600ms cubic-bezier(.2,.7,.2,1) backwards; }
  @keyframes rise { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
</style>
<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#12141A"/><stop offset="1" stop-color="#1C2028"/>
  </linearGradient>
  <radialGradient id="glow" cx="0.88" cy="0.05" r="0.7">
    <stop offset="0" stop-color="${glow}" stop-opacity="0.22"/><stop offset="1" stop-color="${glow}" stop-opacity="0"/>
  </radialGradient>
  <pattern id="dots" width="14" height="14" patternUnits="userSpaceOnUse">
    <circle cx="1" cy="1" r="0.8" fill="#FFFFFF" fill-opacity="0.05"/>
  </pattern>
</defs>
<rect width="${W}" height="204" rx="14" fill="url(#bg)"/>
<rect width="${W}" height="204" rx="14" fill="url(#dots)"/>
<rect width="${W}" height="204" rx="14" fill="url(#glow)"/>
<rect x="0.5" y="0.5" width="${W - 1}" height="203" rx="13.5" fill="none" stroke="#FFFFFF" stroke-opacity="0.07"/>
<g class="head">
  <circle cx="30" cy="31" r="4" fill="${glow}">
    <animate attributeName="r" values="4;5.2;4" dur="2.4s" repeatCount="indefinite"/>
    <animate attributeName="fill-opacity" values="1;0.55;1" dur="2.4s" repeatCount="indefinite"/>
  </circle>
  <text x="44" y="35" font-family="${MONO}" font-size="10.5" letter-spacing="3.2" fill="${SLATE}">SECOND BRAIN · ${esc(vaultName.toUpperCase())}</text>
  <text x="24" y="78" font-family="${SERIF}" font-size="32" font-style="italic" fill="${INK}">${esc(headline)}</text>
  <text x="24" y="104" font-family="${MONO}" font-size="11" fill="${SLATE}">hub <tspan fill="${s.hub !== null ? MINT : SLATE}">${esc(s.hub ?? '— none for this directory')}</tspan></text>
</g>
${tileSvg}
</svg>`
}

/** The band's pill strip: one pill per fact, colored by whether it needs you. */
export function bandSvg(s: VaultSnapshot): { source: string; width: number; alt: string } {
  const { todo, stuck } = summarize(s)
  const pills: { text: string; color: string }[] = [
    { text: todo > 0 ? `${todo} in inbox` : 'inbox empty', color: todo > 0 ? AMBER : MINT },
    { text: s.dashboardStale ? 'dashboard stale' : 'dashboard current', color: s.dashboardStale ? AMBER : MINT },
    { text: s.hub !== null ? `hub · ${s.hub}` : 'no hub here', color: s.hub !== null ? MINT : SLATE },
  ]
  if (stuck > 0) pills.push({ text: `${stuck} stuck draft${stuck > 1 ? 's' : ''}`, color: CORAL })
  const H = 26
  let x = 0
  const parts: string[] = []
  // Label
  parts.push(
    `<text x="2" y="17" font-family="${MONO}" font-size="9.5" letter-spacing="2.4" fill="${SLATE}">VAULT</text>`,
  )
  x = 52
  for (const p of pills) {
    const w = Math.round(p.text.length * 6.7 + 30)
    parts.push(`<g>
  <rect x="${x}" y="2" width="${w}" height="${H - 4}" rx="${(H - 4) / 2}" fill="${PANEL}"/>
  <rect x="${x}" y="2" width="${w}" height="${H - 4}" rx="${(H - 4) / 2}" fill="${p.color}" fill-opacity="0.12" stroke="${p.color}" stroke-opacity="0.45"/>
  <circle cx="${x + 12}" cy="${H / 2}" r="3" fill="${p.color}"/>
  <text x="${x + 21}" y="17" font-family="${MONO}" font-size="11" fill="${INK}">${esc(p.text)}</text>
</g>`)
    x += w + 8
  }
  const width = x - 8

  return {
    source: `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${H}" viewBox="0 0 ${width} ${H}">${parts.join('')}</svg>`,
    width,
    alt: `Vault: ${pills.map(p => p.text).join(', ')}`,
  }
}
