const theme = document.querySelector('.theme')
const home = document.querySelector('#home-window')

function setTheme(dark) {
  document.documentElement.classList.toggle('dark', dark)
  theme.setAttribute('aria-pressed', String(dark))
  if (home) home.src = dark ? '/images/dark.webp' : '/images/connection.webp'
}

try { setTheme(sessionStorage.getItem('theme') === 'dark') } catch { /* Storage is optional. */ }
theme.hidden = false
theme.addEventListener('click', () => {
  const dark = !document.documentElement.classList.contains('dark')
  setTheme(dark)
  try { sessionStorage.setItem('theme', dark ? 'dark' : 'light') } catch { /* Keep the page setting. */ }
})

const screenImage = document.querySelector('#screen')
const views = document.querySelectorAll('[data-view]')
for (const button of views) {
  button.addEventListener('click', () => {
    for (const view of views) view.setAttribute('aria-pressed', String(view === button))
    screenImage.alt = button.dataset.alt
    screenImage.src = '/images/' + button.dataset.view + '.webp'
  })
}
