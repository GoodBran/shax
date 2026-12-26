const still = matchMedia('(prefers-reduced-motion: reduce)')
const press = (buttons, chosen) => { for (const b of buttons) b.setAttribute('aria-pressed', String(b === chosen)) }

/* Film. The host sends files whole, and Safari only streams video in pieces. So load it first, then play. */
const player = document.querySelector('#player')
const play = document.querySelector('#play')
if (player && play) {
  let film
  const load = () => film ??= fetch(player.dataset.src).then(r => {
    if (!r.ok) throw new Error(r.status)
    return r.blob()
  }).then(file => URL.createObjectURL(file)).catch(() => { film = undefined; return player.dataset.src })
  play.setAttribute('role', 'button')
  play.addEventListener('pointerenter', load, { once: true })
  play.addEventListener('keydown', e => { if (e.key === ' ') { e.preventDefault(); play.click() } })
  play.addEventListener('click', async e => {
    e.preventDefault()
    if (play.classList.contains('loading')) return
    play.classList.add('loading')
    play.querySelector('span').textContent = 'Loading…'
    // Loading during the click lets Safari play with sound once the file arrives.
    player.load()
    player.src = await load()
    player.controls = true
    play.hidden = true
    player.focus()
    player.play().catch(() => { /* The controls are there. */ })
  })
  player.addEventListener('ended', () => {
    player.controls = false
    player.load()
    play.hidden = false
    play.classList.remove('loading')
    play.querySelector('span').textContent = 'Play again'
  })
}

/* Maps */
const map = document.querySelector('#map')
const places = document.querySelectorAll('[data-place]')
if (map) {
  const dark = matchMedia('(prefers-color-scheme: dark)')
  const file = code => `/images/map-${code}${dark.matches ? '-dark' : ''}.webp`
  const holder = map.closest('.maps')
  let current = 'jp', turn = 0
  const show = async code => {
    const mine = ++turn, next = new Image(1920, 1080)
    next.className = 'map'
    next.alt = ''
    next.src = file(code)
    try { await next.decode() } catch { return }
    if (mine !== turn) return
    const old = [...holder.children]
    holder.append(next)
    next.offsetWidth // Start from hidden, so it fades in.
    next.classList.add('on')
    setTimeout(() => old.forEach(e => e.remove()), still.matches ? 0 : 500)
  }
  for (const button of places) {
    button.addEventListener('pointerenter', () => { new Image().src = file(button.dataset.place) }, { once: true })
    button.addEventListener('click', () => {
      press(places, button)
      if (current !== button.dataset.place) show(current = button.dataset.place)
    })
  }
  dark.addEventListener('change', () => show(current))
}

/* Status mark: the same outline as the app's, in an 18-point square. */
function outline(progress, hollow) {
  const p = Math.min(1.08, Math.max(0, progress)), m = 9, r = 2.9 + .85 * p, o = 5.1 - .85 * p
  const circle = (x, r) => `M${x - r} ${m}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0Z`
  let d
  if (p < .5) d = circle(m - o, r) + circle(m + o, r)
  else {
    const neck = .02 + 4.36 * (p - .5), bend = (o * o + neck * neck - r * r) / (2 * (r - neck))
    const h = bend + neck, length = Math.hypot(o, h), x = m - o + o / length * r, y = h / length * r
    d = `M${x} ${m - y}A${bend} ${bend} 0 0 0 ${2 * m - x} ${m - y}A${r} ${r} 0 1 1 ${2 * m - x} ${m + y}A${bend} ${bend} 0 0 0 ${x} ${m + y}A${r} ${r} 0 1 1 ${x} ${m - y}Z`
  }
  return hollow > .05 ? d + circle(m + o, hollow) : d
}
const mark = document.querySelector('#mark')
const states = document.querySelectorAll('[data-state]')
if (mark) {
  const shape = mark.querySelector('path')
  const goals = { off: [0, 0], on: [1, 0], lost: [0, 1.6] }
  let now = [1, 0], speed = [0, 0], goal = goals.on, frame = 0, last
  const draw = () => shape.setAttribute('d', outline(...now))
  const step = time => {
    const dt = Math.min(.032, (time - last) / 1000)
    last = time
    let moving = false
    for (const i of [0, 1]) {
      speed[i] += (210 * (goal[i] - now[i]) - 17 * speed[i]) * dt
      now[i] += speed[i] * dt
      moving ||= Math.abs(goal[i] - now[i]) > .001 || Math.abs(speed[i]) > .01
    }
    if (!moving) now = [...goal]
    draw()
    frame = moving ? requestAnimationFrame(step) : 0
  }
  for (const button of states) {
    button.addEventListener('click', () => {
      const state = button.dataset.state
      press(states, button)
      mark.dataset.look = state
      for (const panel of document.querySelectorAll('[data-panel]')) panel.hidden = panel.dataset.panel !== state
      goal = goals[state]
      if (still.matches) { now = [...goal]; draw() } else if (!frame) { last = performance.now(); frame = requestAnimationFrame(step) }
    })
  }
}
