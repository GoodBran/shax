import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

process.chdir(fileURLToPath(new URL('.', import.meta.url)))
const repo = 'https://github.com/GoodBran/shax'
const release = existsSync('release.json') ? JSON.parse(readFileSync('release.json', 'utf8')) : null
if (release && (!/^\d+\.\d+\.\d+$/.test(release.version) || !/^[0-9a-f]{64}$/.test(release.sha256))) {
  throw new Error('Invalid release metadata')
}
const url = release
  ? repo + '/releases/download/v' + release.version + '/Shax-' + release.version + '-macOS-arm64.zip'
  : repo + '/archive/refs/heads/main.zip'
const label = release ? 'Download for Mac' : 'Download source'
const action = '<a class="cta" href="' + url + '"><svg viewBox="0 0 24 24" width="21" height="21" stroke="currentColor" fill="none" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/></svg>' + label + '</a>'
const variables = {
  action,
  version: release?.version ?? 'dev',
  platform: release ? 'macOS 26+ · Apple silicon · <a href="' + repo + '/releases/tag/v' + release.version + '">What’s new in ' + release.version + '</a>'
                    : 'macOS 26+ · Apple silicon · <a href="/support/">Build with Xcode</a>',
  availability: release ? 'The app is signed with Developer ID and notarized by Apple. Unzip the download and drag Shax to Applications.'
                        : 'The source is available now. The ready-to-run Mac download is pending Apple notarization.',
  install: release ? '<a href="' + url + '">Download Shax ' + release.version + '</a>, unzip the file and drag Shax to Applications. Open the app from there. Shax is signed with Developer ID, notarized by Apple and includes Mihomo.'
                   : 'The Mac download is pending Apple notarization. Developers can <a href="' + url + '">download the source</a> and follow the <a href="' + repo + '#build-from-source">build instructions</a> with Xcode 26 and Mihomo.',
  checksum: release ? '<details><summary>Verify the ZIP</summary><p>Compare the output of <code>shasum -a 256</code> on the downloaded ZIP with this SHA-256 digest.</p><p><code>' + release.sha256 + '</code></p></details>' : '',
}
const fill = input => input.replace(/\{\{(\w+)\}\}/g, (_, key) => {
  if (!(key in variables)) throw new Error('Missing variable ' + key)
  return variables[key]
})
const copy = path => cpSync('public/' + path, 'dist/' + path)
mkdirSync('dist', {recursive:true})
for (const path of ['_headers','style.css','tour.js','fonts/figtree.woff2','fonts/OFL.txt']) copy(path)
for (const name of ['connection.webp','dark.webp','gateway.webp','rules.webp','servers.webp','shax.webp','icon.png','ribbon.svg','share.png']) copy('images/' + name)
const source = name => readFileSync('src/' + name + '.html', 'utf8')
const home = source('index')
writeFileSync('dist/index.html', fill(home))
for (const [slug,title] of [['privacy','Privacy'],['support','Support'],['404','Page not found']]) {
  const error = slug === '404'
  const base = error ? 'dist' : 'dist/' + slug
  mkdirSync(base, {recursive:true})
  const content = error ? '<h1>Page not found</h1><p><a href="/">Return to Shax</a></p>' : source(slug)
  const page = home.slice(0, home.indexOf('<main'))
    .replace(/<title>[^]*?<link rel="icon"/, '<title>' + title + ' · Shax for Mac</title>\n  <link rel="icon"')
    .replace('  <script defer src="/tour.js?v={{version}}"></script>', '')
    .replaceAll('href="#tour"', 'href="/#tour"')
    .replaceAll('href="#modes"', 'href="/#modes"')
    .replaceAll('href="#questions"', 'href="/#questions"')
    + '<main id="main"><article>' + content + '</article></main>\n' + home.slice(home.indexOf('<footer>'))
  writeFileSync(base + (error ? '/404.html' : '/index.html'), fill(page))
}
