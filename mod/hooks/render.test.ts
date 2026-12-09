import { expect, test } from 'claude-code/testing'

import type { VaultSnapshot } from '../types'

const SNAP: VaultSnapshot = {
  vault: '/Users/x/MyVault',
  helpers: '/h',
  inbox: [{ title: 'A capture', file: 'a.md', uri: 'obsidian://a' }],
  hub: 'second-brain',
  hubSessions: [{ date: '2026-10-07', title: 'Mod work', uri: 'obsidian://s' }],
  drafts: [{ sid: 'abc', state: 'crashed', note: 'never finalized', path: '/d.md' }],
  hooks: [{ name: 'stop', last: '2026-10-08T12:00' }],
  dashboardStale: true,
}
const SITE = { scroll: { offset: 0, bodyRows: 40 }, view: {} }

test('pane and band draw on every surface; Svg only where the surface has it', async ($, on) => {
  // The snapshot script and `open` stand in for the real processes.
  on('process.run', async () => ({ value: { exitCode: 0, stdout: JSON.stringify(SNAP), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }))
  on('ui.open', async () => ({ value: { isPlaced: true as const } }))
  await $.command.run({
    command: 'vault',
    args: '',
    origin: { kind: 'composer' },
    presentation: { isFullscreen: true, columns: 160 },
  })
  for (const surface of ['terminal', 'desktop', 'mobile'] as const) {
    const pane = await $.ui.mount({
      plugin: 'second-brain-mod',
      surface,
      component: 'Pane',
      requestId: 'vault',
      props: { title: 'Second brain', isFocused: true, bodyColumns: 80, placement: 'dock', ...SITE },
    })
    expect(await pane.find({ key: 'refresh' })).toBeDefined()
    const hero = await pane.find({ type: 'Svg' })
    const title = await pane.find({ type: 'Text', text: /S E C O N D/ })
    if (surface === 'terminal') expect(title).toBeDefined()
    else expect(title).toBeUndefined()
    if (surface === 'terminal') expect(hero).toBeUndefined()
    else expect(hero).toBeDefined()
    await pane.unmount()

    const band = await $.ui.mount({
      plugin: 'second-brain-mod',
      surface,
      component: 'AbovePrompt',
      props: { hasSurvey: false, isWorking: false, maxRows: 4, bodyColumns: 80, ...SITE },
    })
    expect(await band.find({ key: 'open' })).toBeDefined()
    // The terminal keeps its text line; the others draw the pill strip.
    const line = await band.find({ type: 'Text', text: /Vault: .*inbox/ })
    if (surface === 'terminal') expect(line).toBeDefined()
    else expect(line).toBeUndefined()
    await band.unmount()
  }

  // The full-width desktop pane lays the sections out in two columns.
  const wide = await $.ui.mount({
    plugin: 'second-brain-mod',
    surface: 'desktop',
    component: 'Pane',
    requestId: 'vault',
    props: { title: 'Second brain', isFocused: true, bodyColumns: 160, placement: 'dock', ...SITE },
  })
  expect(await wide.find({ key: 'dashboard' })).toBeDefined()
  expect(await wide.find({ type: 'Svg' })).toBeDefined()
  await wide.unmount()
})
