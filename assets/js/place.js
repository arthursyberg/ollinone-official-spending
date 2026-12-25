// What the User looks at stays where it is when an update puts something above it. The
// browser can't do this itself, as LiveView takes rows out and puts them back in, so its
// own way is turned off in app.css. Only what has an id is known again.
let held = null

export function holdPlace() {
  held = null
  if (window.scrollY === 0) return

  for (const element of document.querySelectorAll("main [id]")) {
    const {top, height} = element.getBoundingClientRect()
    if (height > 0 && top >= 0 && top < window.innerHeight) {
      held = {id: element.id, top}
      return
    }
  }
}

export function keepPlace() {
  const element = held && document.getElementById(held.id)
  if (element) window.scrollBy({top: element.getBoundingClientRect().top - held.top, behavior: "instant"})
  held = null
}
