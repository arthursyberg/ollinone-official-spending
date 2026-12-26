// Narrow-screen navigation menu toggle, closed by Escape, outside click, or navigation.
let menuOpen = false

function setMenu(top, open) {
  menuOpen = open
  top.classList.toggle("open", open)
  const toggle = top.querySelector("[data-menu-toggle]")
  if (toggle) toggle.setAttribute("aria-expanded", String(open))
}

export function keepMenu() {
  if (!menuOpen) return
  const top = document.querySelector(".top")
  if (top) setMenu(top, true)
}

document.addEventListener("click", event => {
  const toggle = event.target.closest("[data-menu-toggle]")
  if (toggle) {
    const top = toggle.closest(".top")
    if (top) setMenu(top, !top.classList.contains("open"))
    return
  }

  const openTop = document.querySelector(".top.open")
  if (!openTop) return

  if (!event.target.closest(".top") || event.target.closest(".top-drawer a")) {
    setMenu(openTop, false)
  }
})

window.addEventListener("keydown", event => {
  if (event.key !== "Escape") return
  const openTop = document.querySelector(".top.open")
  if (!openTop) return
  setMenu(openTop, false)
  openTop.querySelector("[data-menu-toggle]")?.focus()
})

window.addEventListener("phx:navigate", () => {
  const openTop = document.querySelector(".top.open")
  if (openTop) setMenu(openTop, false)
  else menuOpen = false
})
