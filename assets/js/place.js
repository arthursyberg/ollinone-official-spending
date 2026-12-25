// What the User looks at stays where it is when an update puts something above it, and
// what has the focus keeps it. The browser can do neither, as LiveView takes rows out and
// puts them back in, and LiveView itself only gives the focus back to what is typed in.
// So the browser's own way is turned off in app.css. Only what has an id is known again.
let seen = null
let focused = null

export function holdPlace() {
  focused = document.activeElement
  seen = window.scrollY === 0 ? null : firstSeen()
}

function firstSeen() {
  for (const element of document.querySelectorAll("main [id]")) {
    const {top, height} = element.getBoundingClientRect()
    const visible = height > 0 && top >= 0 && top < window.innerHeight
    if (visible && !sticks(element)) return {id: element.id, top}
  }
  return null
}

// That stays where it is anyway, whatever moves below it.
function sticks(element) {
  for (let up = element; up; up = up.parentElement) {
    if (["sticky", "fixed"].includes(getComputedStyle(up).position)) return true
  }
  return false
}

export function keepPlace() {
  const lost = !document.activeElement || document.activeElement === document.body
  if (lost && focused?.isConnected) focused.focus({preventScroll: true})

  const element = seen && document.getElementById(seen.id)
  if (element) window.scrollBy({top: element.getBoundingClientRect().top - seen.top, behavior: "instant"})
  seen = focused = null
}
