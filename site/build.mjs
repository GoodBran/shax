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
const action = `<a class="download" href="${download}"><svg viewBox="0 0 24 24" width="21" height="21" stroke="currentColor" fill="none" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/></svg>Download for Mac</a>`
const brand = '<a class="brand" href="/"><img src="/images/icon.png" width="54" height="54" alt="">Span</a>'
const external = '<svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-linecap="round" stroke-width="1.65" aria-hidden="true"><path d="M3.5 12.5 12.5 3.5M4 3.5h8.5V12"/></svg>'
const source = name => readFileSync('src/' + name + '.html', 'utf8')
const shell = source('layout')
const pages = [
  ['index', 'Span — A native proxy client for Mac', 'Connect to your own servers, compare locations and share a connection with other devices. A Universal app for Apple silicon and Intel Macs.'],
  ['support', 'Support · Span for Mac', 'Install Span, import a subscription, set up the network helper and connect your other devices.'],
  ['privacy', 'Privacy · Span for Mac', 'How Span stores profiles on your Mac and which services receive network requests.'],
  ['404', 'Page not found · Span', 'Return to Span for Mac.'],
]

// Only ship the assets listed here. Keep local exports and stale downloads out of the site.
rmSync('dist', { force: true, recursive: true })
mkdirSync('dist')
const images = ['icon.png', 'share.png', 'coast.svg', 'connection.webp', 'dark.webp', 'locations.webp',
  'gateway.webp', 'subscriptions.webp', 'rules.webp']
for (const path of ['_headers', 'style.css', 'tour.js', 'fonts/figtree.woff2', 'fonts/OFL.txt', ...images.map(image => 'images/' + image)]) {
  cpSync('public/' + path, 'dist/' + path)
}
for (const [name, title, description] of pages) {
  const error = name === '404'
  const path = name === 'index' || error ? '/' : '/' + name + '/'
  const canonical = error ? '<meta name="robots" content="noindex">' : `<link rel="canonical" href="${site + path}">`
  const fields = { site, repo, version, release, zip, download, sha256, action, brand, external, title, path, description, canonical }
  const body = error ? '<h1>Page not found</h1><p><a href="/">Return to Span</a></p>' : source(name)
  const content = name === 'index' ? body : '<article class="guide">' + body + '</article>'
  const html = shell.replace('{{content}}', content).replace(/\{\{(\w+)\}\}/g, (_, key) => {
    if (!Object.hasOwn(fields, key)) throw new Error('Unknown variable ' + key)
    return fields[key]
  })
  mkdirSync('dist' + path, { recursive: true })
  writeFileSync('dist' + path + (error ? '404.html' : 'index.html'), html)
}
