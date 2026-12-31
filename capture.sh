#!/usr/bin/env bash
set -euo pipefail

: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL to capture.}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to an output directory outside the source tree.}"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CAPTURE_DIR="$(/usr/bin/time -p realpath -m -- "$CAPTURE_DIR")"
case "$CAPTURE_DIR" in
  "$PROJECT_DIR"|"$PROJECT_DIR"/*) echo "CAPTURE_DIR must be outside the project tree: $CAPTURE_DIR" >&2; exit 1 ;;
esac
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"

# Use the preinstalled Playwright runtime and always close the browser opened here.
/usr/bin/time -p node - "$CAPTURE_URL" "$CAPTURE_DIR" "$PROJECT_DIR" <<'NODE'
const { createRequire } = require('node:module')
const { mkdirSync, readFileSync } = require('node:fs')
const { join, resolve, sep } = require('node:path')
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const requireFromRuntime = createRequire(join(runtime, 'package.json'))
const { chromium } = requireFromRuntime('playwright')
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
const url = process.argv[2]
const output = resolve(process.argv[3])
const project = resolve(process.argv[4])
const transient = error => Object.assign(error, { exitCode: 75 })
if (output === project || output.startsWith(project + sep)) {
  throw new Error(`CAPTURE_DIR must be outside the project tree: ${output}`)
}
let browser

async function capture(name, width, height) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(transient)
  page.setDefaultTimeout(30000)
  const runtimeErrors = []
  page.on('pageerror', error => runtimeErrors.push(error.message))
  page.on('response', response => {
    const type = response.request().resourceType()
    if (response.status() >= 400 && ['document', 'script'].includes(type)) runtimeErrors.push(`HTTP ${response.status()} loading ${response.url()}`)
  })
  page.on('requestfailed', request => {
    if (request.resourceType() === 'document' || request.resourceType() === 'script') runtimeErrors.push(`Failed to load ${request.url()}: ${request.failure()?.errorText || 'network error'}`)
  })
  let response
  try {
    response = await page.goto(url, { waitUntil: 'load', timeout: 45000 })
  } catch (error) {
    await page.close().catch(() => {})
    throw transient(error)
  }
  if (!response || !response.ok()) {
    await page.close().catch(() => {})
    const status = response?.status()
    throw Object.assign(new Error(`Preview navigation failed with HTTP ${status ?? 'no response'}`), {
      exitCode: !status || [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1
    })
  }
  try {
    try {
      await page.waitForFunction(() => {
        const canvas = document.querySelector('#game')
        return document.readyState === 'complete' && window.THREE && canvas && canvas.width > 0 && canvas.height > 0
      }, null, { timeout: 30000 })
    } catch (error) {
      throw new Error(`Game rendering did not become ready: ${error.message}`)
    }
    await page.waitForTimeout(1200)
    const rendered = await page.evaluate(() => {
      const canvas = document.querySelector('#game')
      const gl = canvas?.getContext('webgl2') || canvas?.getContext('webgl')
      const hud = document.querySelector('#brand')?.textContent?.trim()
      return { canvas: !!canvas, width: canvas?.width || 0, height: canvas?.height || 0, webgl: !!gl, hud }
    })
    if (!rendered.canvas || !rendered.webgl || rendered.width < 100 || rendered.height < 100 || !rendered.hud) {
      throw new Error(`Game did not render correctly (${JSON.stringify(rendered)})`)
    }
    if (runtimeErrors.length) throw new Error(`Browser runtime errors: ${runtimeErrors.join(' | ')}`)
    try {
      await page.screenshot({ path: join(output, `final-${name}.png`), timeout: 30000 })
    } catch (error) {
      if (error.name === 'TimeoutError' || !browser.isConnected()) throw transient(error)
      throw error
    }
    console.log(`Saved ${name} screenshot at ${width}x${height}: ${join(output, `final-${name}.png`)}`)
  } catch (error) {
    if (!browser.isConnected()) throw transient(error)
    throw error
  } finally {
    await page.close().catch(() => {})
  }
}

;(async () => {
  mkdirSync(output, { recursive: true })
  if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim()
  try {
    browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(transient)
    await capture('desktop', 1280, 800)
    await capture('mobile', 390, 844)
  } finally {
    await browser?.close().catch(error => { throw transient(error) })
  }
})().catch(error => {
  console.error(error)
  process.exitCode = error.exitCode || 1
})
NODE
