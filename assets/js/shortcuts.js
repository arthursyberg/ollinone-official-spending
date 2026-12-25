// Keys that do what something on the page does: it has the key in `data-shortcut`, and is
// clicked. Their list is in Layouts.shortcuts, and `?` opens it. A key is left alone while
// someone types, with Ctrl, Alt or Cmd, which are the browser's and the screen reader's,
// and while a dialog is open. All of them can be turned off, as some people speak to their
// computer or press keys by accident.
const off = "shortcuts-off"
// Where a letter is typed, or chooses something
const typed = "input:not([type=checkbox], [type=radio], [type=button], [type=submit]), textarea, select, [contenteditable], [role=textbox]"

const list = () => document.getElementById("shortcuts")
const visible = element => element.checkVisibility() && !element.disabled

function pressed(event) {
  if (event.defaultPrevented || event.repeat || event.isComposing) return
  if (event.ctrlKey || event.altKey || event.metaKey) return
  if (event.key.length !== 1 || event.target.closest?.(typed)) return
  if (localStorage.getItem(off) || document.querySelector("dialog[open]")) return

  const key = CSS.escape(event.key.toLowerCase())
  const found = [...document.querySelectorAll(`[data-shortcut="${key}"]`)].find(visible)
  if (!found) return
  event.preventDefault()
  found.click()
}

window.addEventListener("keydown", pressed)

document.addEventListener("click", event => {
  if (event.target.closest("[data-open-shortcuts]")) {
    list().querySelector("input").checked = !localStorage.getItem(off)
    list().showModal()
  }
  // Its button, or beside it, which is on the dialog itself
  if (event.target === list() || event.target.closest("#shortcuts [data-close]")) list().close()
})

document.addEventListener("change", event => {
  if (!event.target.matches("[data-use-shortcuts]")) return
  if (event.target.checked) localStorage.removeItem(off)
  else localStorage.setItem(off, "1")
})

// The search is on the page with all Transactions, whose field then has the focus.
const field = () => document.querySelector("#find input[type=search]")

document.addEventListener("click", event => {
  if (event.ctrlKey || event.metaKey || event.shiftKey || !event.target.closest("[data-search]")) return
  if (!field()) return
  event.preventDefault()
  event.stopImmediatePropagation()
  field().focus()
}, true)

window.addEventListener("phx:page-loading-stop", () => {
  if (location.hash === "#find") field()?.focus()
})
