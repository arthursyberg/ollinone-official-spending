// Touch and keyboard access for charts, the month circle, money flow and bubbles.
// On touch-only devices, the first tap on a picture item shows its details in place
// instead of navigating away; a second tap (or the readout's link) opens what is behind it.

let lastPointer = ""
let activeAtDown = null

document.addEventListener(
  "pointerdown",
  event => {
    lastPointer = event.pointerType
    const item = event.target.closest("[data-picture-item]")
    activeAtDown = item && item.classList.contains("active") ? item : null
  },
  true,
)

function touchOnly() {
  return lastPointer === "touch" || matchMedia("(hover: none)").matches
}

function showTip(picture, item) {
  const box = picture.querySelector(".picture-tip")
  if (!box) return

  const text = item.dataset.tip
  if (!text) {
    box.hidden = true
    return
  }

  box.querySelector("[data-tip-text]").textContent = text
  const link = box.querySelector(".picture-tip-link")
  const href = item.getAttribute("href")
  if (link) {
    if (href) {
      link.setAttribute("href", href)
      link.hidden = false
    } else {
      link.removeAttribute("href")
      link.hidden = true
    }
  }
  box.hidden = false
}

function clearPicture(picture) {
  for (const item of picture.querySelectorAll("[data-picture-item].active")) {
    item.classList.remove("active")
  }
  const box = picture.querySelector(".picture-tip")
  if (box) box.hidden = true
}

function activate(picture, item) {
  clearPicture(picture)
  item.classList.add("active")
  if (picture.hasAttribute("data-roving")) {
    for (const other of picture.querySelectorAll("[data-picture-item]")) {
      other.setAttribute("tabindex", other === item ? "0" : "-1")
    }
  }
  showTip(picture, item)
}

function toggle(picture, item, active) {
  if (active) {
    clearPicture(picture)
  } else {
    activate(picture, item)
  }
}

document.addEventListener("click", event => {
  const tipLink = event.target.closest(".picture-tip-link")
  if (tipLink) {
    const picture = tipLink.closest("[data-picture]")
    const active = picture?.querySelector("[data-picture-item].active")
    if (active && active.tagName.toLowerCase() === "a") {
      event.preventDefault()
      active.click()
    }
    return
  }

  const item = event.target.closest("[data-picture-item]")
  if (!item) {
    for (const picture of document.querySelectorAll("[data-picture]")) {
      if (!picture.contains(event.target)) clearPicture(picture)
    }
    return
  }

  const picture = item.closest("[data-picture]")
  const isLink = item.tagName.toLowerCase() === "a" && item.hasAttribute("href")

  if (isLink) {
    if (touchOnly() && activeAtDown !== item) {
      event.preventDefault()
      event.stopImmediatePropagation()
      activate(picture, item)
    }
  } else {
    toggle(picture, item, activeAtDown === item)
  }
}, true)

document.addEventListener("focusin", event => {
  const item = event.target.closest("[data-picture-item]")
  if (!item) return
  const picture = item.closest("[data-picture]")
  activate(picture, item)
})

document.addEventListener("keydown", event => {
  const item = event.target.closest("[data-picture-item]")
  if (!item) return
  const picture = item.closest("[data-picture]")

  if ((event.key === "Enter" || event.key === " ") && item.tagName.toLowerCase() !== "a") {
    event.preventDefault()
    toggle(picture, item, item.classList.contains("active"))
    return
  }

  if (!picture.hasAttribute("data-roving")) return

  const items = [...picture.querySelectorAll("[data-picture-item]")]
  const index = items.indexOf(item)
  if (index === -1) return

  let next = -1
  if (event.key === "ArrowRight" || event.key === "ArrowDown") {
    next = (index + 1) % items.length
  } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
    next = (index - 1 + items.length) % items.length
  } else if (event.key === "Home") {
    next = 0
  } else if (event.key === "End") {
    next = items.length - 1
  }

  if (next !== -1) {
    event.preventDefault()
    activate(picture, items[next])
    items[next].focus()
  }
})
