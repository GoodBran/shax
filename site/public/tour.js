const tour = document.querySelector('.views')
const picture = document.querySelector('#screen')
const revision = new URL(picture.src).search
const status = document.querySelector('#description')
const captions = {
  connection: 'Shax showing a TUN connection and a live traffic graph',
  servers: 'Servers grouped by subscription with protocol and latency for each server',
  rules: 'Domain rules with Direct, Proxy and Block actions',
  gateway: 'Gateway with one router and DNS address and two allowed devices',
  dark: 'A connected Shax window in dark mode',
}

tour.hidden = false
let requested = 'connection'
for (const button of tour.querySelectorAll('button')) {
  button.addEventListener('click', async () => {
    const shot = button.dataset.shot
    requested = shot
    const next = new Image()
    next.src = '/images/' + shot + '.webp' + revision
    try {
      await next.decode()
    } catch {
      if (requested === shot) status.textContent = 'Preview unavailable. Please try again.'
      return
    }
    if (requested !== shot) return
    picture.src = next.src
    picture.alt = captions[shot]
    status.textContent = captions[shot]
    for (const option of tour.querySelectorAll('button')) {
      option.setAttribute('aria-pressed', String(option === button))
    }
  })
}

const diagram = document.querySelector('.diagram')
const modes = document.querySelectorAll('[data-mode]')
for (const mode of modes) {
  mode.addEventListener('toggle', () => {
    if (mode.open) {
      for (const other of modes) {
        if (other !== mode) other.open = false
      }
    }
    diagram.dataset.route = [...modes].find(element => element.open)?.dataset.mode ?? 'none'
  })
}
