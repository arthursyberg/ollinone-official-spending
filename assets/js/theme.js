// Light or dark follows the browser until the User switches it. The server
// reads the cookie to draw the page in the right one at once (Layouts.root).
const prefersDark = matchMedia("(prefers-color-scheme: dark)")
const root = document.documentElement

document.addEventListener("click", event => {
  if (!event.target.closest("[data-switch-theme]")) return
  const browser = prefersDark.matches ? "dark" : "light"
  const next = (root.dataset.theme || browser) === "dark" ? "light" : "dark"
  if (next === browser) {
    // Back to following the browser.
    delete root.dataset.theme
    document.cookie = "theme=; path=/; max-age=0; secure; samesite=lax"
  } else {
    root.dataset.theme = next
    document.cookie = `theme=${next}; path=/; max-age=31536000; secure; samesite=lax`
  }
})
