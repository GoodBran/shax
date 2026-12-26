import { createHash } from 'node:crypto'
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const site = 'https://span.goodbran.com'
const repo = 'https://github.com/GoodBran/span'
const { version, sha256 } = JSON.parse(readFileSync('release.json', 'utf8'))
if (!/^\d+\.\d+\.\d+$/.test(version) || !/^[0-9a-f]{64}$/.test(sha256)) {
  throw new Error('Invalid release metadata')
}
const zip = 'Span-' + version + '-macOS-universal.zip'
const release = repo + '/releases/tag/v' + version
const download = repo + '/releases/download/v' + version + '/' + zip
// The connected mark, as drawn by Sources/Shax/Merge.swift.
const mark = 'M7.509 6.103A2.162 2.162 0 0 0 10.491 6.103A4 4 0 1 1 10.491 11.897A2.162 2.162 0 0 0 7.509 11.897A4 4 0 1 1 7.509 6.103Z'
const brand = `<a class="brand" href="/"><svg viewBox="0 0 18 18" aria-hidden="true"><path fill="currentColor" d="${mark}"/></svg>Span</a>`
const source = name => readFileSync('src/' + name + '.html', 'utf8')
const shell = source('layout')
const pages = [
  ['index', 'Span · The proxy app for your Mac', 'Add your own servers, see where you’re connected on a map, and switch countries from the menu bar. For macOS 15 or later on Apple silicon and Intel.'],
  ['support', 'Support · Span for Mac', 'Install Span, add a subscription, set up the Network Helper and share a connection with your other devices.'],
  ['privacy', 'Privacy · Span for Mac', 'How Span stores profiles on your Mac and which services receive network requests.'],
  ['404', 'Page not found · Span', 'Return to Span for Mac.'],
]

// Only ship the assets listed here. Keep local exports and stale downloads out of the site.
rmSync('dist', { force: true, recursive: true })
mkdirSync('dist')
const both = name => [name + '.webp', name + '-dark.webp']
const places = ['jp', 'sg', 'hk', 'us', 'gb', 'de']
const files = ['_headers', 'style.css', 'site.js', 'fonts/figtree.woff2', 'fonts/OFL.txt', 'film/span.mp4', 'film/poster.webp',
  ...['icon.png', 'share.png', 'feedtv.svg', 'feedtv-dark.svg', ...['connection', 'rules', 'panel', 'panel-off', 'panel-lost', ...places.map(p => 'map-' + p)].flatMap(both)].map(image => 'images/' + image)]
for (const path of files) cpSync('public/' + path, 'dist/' + path)
// The flags come straight from the app.
for (const place of places) cpSync(`../Sources/Shax/Artwork/Flags/${place.toUpperCase()}.svg`, `dist/images/flags/${place.toUpperCase()}.svg`)
cpSync('../Sources/Shax/Artwork/Flags/LICENSE.txt', 'dist/images/flags/LICENSE.txt')
// A new address for each change, so a cached copy never mixes with a new page.
const hash = createHash('sha256')
for (const path of ['style.css', 'site.js', 'film/span.mp4']) hash.update(readFileSync('public/' + path))
const stamp = hash.digest('hex').slice(0, 10)
for (const [name, title, description] of pages) {
  const error = name === '404'
  const path = name === 'index' || error ? '/' : '/' + name + '/'
  const canonical = error ? '<meta name="robots" content="noindex">' : `<link rel="canonical" href="${site + path}">`
  const fields = { site, repo, version, release, zip, download, sha256, mark, brand, stamp, title, path, description, canonical, footer: name === 'index' ? 'closing' : 'plain' }
  const body = error ? '<h1>Page not found</h1><p><a href="/">Return to Span</a></p>' : source(name)
  const content = name === 'index' ? body : '<article class="guide">' + body + '</article>'
  const html = shell.replace('{{content}}', () => content).replace('{{closing}}', () => name === 'index' ? source('closing') : '').replace(/\{\{(\w+)\}\}/g, (_, key) => {
    if (!Object.hasOwn(fields, key)) throw new Error('Unknown variable ' + key)
    return fields[key]
  })
  mkdirSync('dist' + path, { recursive: true })
  writeFileSync('dist' + path + (error ? '404.html' : 'index.html'), html)
}
