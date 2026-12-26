// Render film.html to an MP4 with its soundtrack. Needs Chrome, ffmpeg, and Python with numpy.
//   node site/film/render.mjs            the whole film
//   node site/film/render.mjs --at 8,12  single frames, to look at
//   node site/film/render.mjs --stills   the poster and share image only
import { spawn, execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = fileURLToPath(new URL('.', import.meta.url))
const FPS = 60, LENGTH = 34, WORKERS = 4
const work = join(here, '../../.build/film')
const single = process.argv.includes('--at') && process.argv[process.argv.indexOf('--at') + 1].split(',').map(Number)
const images = join(here, '../public/images'), film = join(here, '../public/film')
const chrome = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

async function open(file = 'film.html', width = 1920, height = 1080) {
  const profile = mkdtempSync(join(tmpdir(), 'span-film-'))
  const child = spawn(chrome, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + profile, '--no-first-run',
    '--hide-scrollbars', '--force-device-scale-factor=1', '--force-color-profile=srgb', '--allow-file-access-from-files', '--window-size=1920,1080', 'about:blank'],
    { stdio: ['ignore', 'ignore', 'pipe'] })
  const port = await new Promise((resolve, reject) => {
    let log = ''
    child.stderr.on('data', d => { log += d; const m = log.match(/ws:\/\/[^:]+:(\d+)/); if (m) resolve(m[1]) })
    child.on('exit', () => reject(new Error('Chrome closed: ' + log)))
  })
  const [page] = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).filter(t => t.type === 'page')
  const socket = new WebSocket(page.webSocketDebuggerUrl)
  await new Promise(r => { socket.onopen = r })
  let id = 0
  const waiting = new Map()
  socket.onmessage = ({ data }) => { const m = JSON.parse(data); if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); m.error ? w[1](new Error(m.error.message)) : w[0](m.result) } }
  const send = (method, params = {}) => new Promise((...w) => { waiting.set(++id, w); socket.send(JSON.stringify({ id, method, params })) })
  const run = async expression => {
    const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text)
    return r.result.value
  }
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false })
  await send('Page.enable')
  await send('Page.navigate', { url: new URL(file, import.meta.url).href })
  for (let i = 0; i < 100 && !await run(`document.readyState === 'complete' && location.protocol === 'file:'`); i++) await new Promise(r => setTimeout(r, 100))
  await run('document.fonts.ready.then(() => window.ready).then(() => true)')
  return {
    async shot(t) {
      if (t !== undefined) await run(`seek(${t})`)
      const { data } = await send('Page.captureScreenshot', { format: 'png', optimizeForSpeed: true })
      return Buffer.from(data, 'base64')
    },
    async close() {
      await new Promise(done => { child.removeAllListeners('exit'); child.on('exit', done); send('Browser.close').catch(() => child.kill()) })
      rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 })
    },
  }
}

async function stills() {
  const page = await open(), share = await open('share.html', 1200, 630)
  writeFileSync(join(work, 'poster.png'), await page.shot(9.75))
  writeFileSync(join(images, 'share.png'), await share.shot())
  await Promise.all([page.close(), share.close()])
  execFileSync('cwebp', ['-quiet', '-q', '86', join(work, 'poster.png'), '-o', join(film, 'poster.webp')])
}

mkdirSync(work, { recursive: true })
mkdirSync(film, { recursive: true })
if (process.argv.includes('--stills')) await stills()
else if (single) {
  const page = await open()
  for (const t of single) writeFileSync(join(work, `at-${t.toFixed(2)}.png`), await page.shot(t))
  await page.close()
} else {
  const total = LENGTH * FPS, size = Math.ceil(total / WORKERS)
  // Each worker renders one stretch, then the stretches join without another encode.
  const parts = await Promise.all(Array.from({ length: WORKERS }, async (_, w) => {
    const file = join(work, `part-${w}.mkv`), page = await open()
    const ffmpeg = spawn('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'image2pipe', '-c:v', 'png', '-r', String(FPS), '-i', '-', '-c:v', 'libx264', '-preset', 'ultrafast', '-qp', '0', '-pix_fmt', 'yuv444p', file], { stdio: ['pipe', 'inherit', 'inherit'] })
    const closed = new Promise((resolve, reject) => ffmpeg.on('exit', code => code ? reject(new Error('ffmpeg ' + code)) : resolve()))
    for (let i = w * size; i < Math.min(total, (w + 1) * size); i++) {
      if (!ffmpeg.stdin.write(await page.shot(i / FPS))) await new Promise(r => ffmpeg.stdin.once('drain', r))
    }
    ffmpeg.stdin.end()
    await closed
    await page.close()
    return file
  }))
  const music = join(work, 'music.wav'), list = join(work, 'parts.txt')
  execFileSync('python3', [join(here, 'music.py'), music], { stdio: 'inherit' })
  writeFileSync(list, parts.map(p => `file '${p}'\n`).join(''))
  const target = join(film, 'span.mp4')
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', list, '-i', music,
    '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p', '-c:v', 'libx264', '-preset', 'slow', '-crf', '21', '-profile:v', 'high', '-tune', 'animation',
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-g', '120', '-c:a', 'aac', '-b:a', '192k', '-t', String(LENGTH), '-movflags', '+faststart', target], { stdio: 'inherit' })
  await stills()
  for (const p of parts) rmSync(p)
  console.log('Rendered ' + target)
}
