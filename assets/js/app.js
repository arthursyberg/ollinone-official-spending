import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks} from "phoenix-colocated/spending"
import topbar from "../vendor/topbar"
import "./theme"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  // The offset, in minutes, is for what "today" is here (SpendingWeb.Today).
  params: () => ({_csrf_token: csrfToken, utc_offset: -new Date().getTimezoneOffset()}),
  hooks,
})

window.addEventListener("phx:page-loading-start", () => {
  topbar.config({barColors: {0: getComputedStyle(document.body).color}})
  topbar.show(300)
})
window.addEventListener("phx:page-loading-stop", () => topbar.hide())

liveSocket.connect()
window.liveSocket = liveSocket
