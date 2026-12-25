//go:build integration

package seam2

import (
	"encoding/json"
	"html"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/arthursyberg/OllinOne/test/integration/harness"
)

// livePage is a page open in a browser, connected to Spending as LiveView's
// own script does when it can't have a WebSocket (Phoenix's long polling).
type livePage struct {
	client *harness.Client
	poll   string
	// What Spending sent that nobody has read yet.
	inbox []message
}

type message struct {
	event   string
	payload string
}

// connectPage does what the page's script does once the browser has loaded
// it. It returns nil and Spending's reason when Spending refuses the page:
// this browser has no session, or the Hub just refused to renew it.
func connectPage(t *testing.T, c *harness.Client, loaded *harness.Response) (*livePage, string) {
	t.Helper()
	csrf := attribute(t, loaded, `<meta name="csrf-token" content="([^"]+)"`)
	topic := "lv:" + attribute(t, loaded, `<div id="([^"]+)" data-phx-main`)

	p := &livePage{client: c, poll: spendingURL + "/live/longpoll?" +
		url.Values{"vsn": {"2.0.0"}, "_csrf_token": {csrf}}.Encode()}
	var opened struct {
		Token string `json:"token"`
	}
	c.DoURLWithHeaders(http.MethodGet, p.poll, nil, origin).JSON(t, &opened)
	if opened.Token == "" {
		t.Fatal("Spending opened no connection for the page")
	}
	p.poll += "&token=" + url.QueryEscape(opened.Token)

	join := []any{"1", "1", topic, "phx_join", map[string]any{
		"url":     spendingURL + "/",
		"params":  map[string]any{"_csrf_token": csrf, "_mounts": 0},
		"session": attribute(t, loaded, `data-phx-session="([^"]+)"`),
		"static":  attribute(t, loaded, `data-phx-static="([^"]+)"`),
	}}
	wantStatus(t, "connecting the page", c.DoURLWithHeaders(http.MethodPost, p.poll, join, origin), http.StatusOK)

	reply := p.next(t, "phx_reply", 15*time.Second)
	if !strings.Contains(reply, `"status":"ok"`) {
		return nil, reply
	}
	return p, reply
}

var origin = http.Header{"Origin": {spendingURL}}

// next waits for an event from Spending and returns its payload.
func (p *livePage) next(t *testing.T, event string, timeout time.Duration) string {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		for i, m := range p.inbox {
			if m.event == event {
				p.inbox = p.inbox[i+1:]
				return m.payload
			}
		}
		if time.Now().After(deadline) {
			t.Fatalf("the page got no %s within %s, only %v", event, timeout, p.inbox)
		}
		var polled struct {
			Messages []string `json:"messages"`
		}
		r := p.client.DoURLWithHeaders(http.MethodGet, p.poll, nil, origin)
		wantStatus(t, "the open page listening", r, http.StatusOK)
		r.JSON(t, &polled)
		for _, raw := range polled.Messages {
			var m [5]json.RawMessage // join ref, ref, topic, event, payload
			if err := json.Unmarshal([]byte(raw), &m); err != nil {
				t.Fatalf("message %q: %v", raw, err)
			}
			var name string
			_ = json.Unmarshal(m[3], &name)
			p.inbox = append(p.inbox, message{name, string(m[4])})
		}
	}
}

func attribute(t *testing.T, page *harness.Response, pattern string) string {
	t.Helper()
	m := regexp.MustCompile(pattern).FindSubmatch(page.Body)
	if m == nil {
		t.Fatalf("no %s in the page:\n%s", pattern, page.Body)
	}
	return html.UnescapeString(string(m[1]))
}

// wantOpen connects the page, which must greet username.
func wantOpen(t *testing.T, what string, c *harness.Client, loaded *harness.Response, username string) *livePage {
	t.Helper()
	p, reply := connectPage(t, c, loaded)
	if p == nil || !strings.Contains(reply, "Hello, "+username) {
		t.Fatalf("%s: got %s, want the page to greet %s", what, reply, username)
	}
	return p
}

// wantShutOut connects the page, which must be refused for want of a session.
func wantShutOut(t *testing.T, what string, c *harness.Client, loaded *harness.Response) {
	t.Helper()
	if p, reply := connectPage(t, c, loaded); p != nil || !strings.Contains(reply, `"status":401`) {
		t.Fatalf("%s: got %s, want 401", what, reply)
	}
}
