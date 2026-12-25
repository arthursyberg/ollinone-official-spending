//go:build integration

package seam2

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/arthursyberg/OllinOne/test/integration/harness"
)

func TestSpendingInstallsAndPassesItsHealthCheck(t *testing.T) {
	t.Parallel()
	hub, admin := spendingHub(t, spendingImages(t).release)
	wantShopPictures(t, admin)

	started := time.Now()
	r := installSpending(t, admin)
	t.Logf("installed and healthy in %s", time.Since(started).Round(time.Second))
	var installed struct {
		App struct {
			ID  string `json:"id"`
			URL string `json:"url"`
		} `json:"app"`
	}
	r.JSON(t, &installed)
	if installed.App.ID != spendingID || installed.App.URL != spendingURL {
		t.Fatalf("installed %+v, want %s at %s", installed.App, spendingID, spendingURL)
	}

	health := hub.Client(t).WithTimeout(5*time.Second).DoURL(http.MethodGet, spendingURL+"/healthz", nil)
	wantStatus(t, "Spending's health check", health, http.StatusOK)
	if string(health.Body) != "ok" {
		t.Fatalf("health check said %q, want ok", health.Body)
	}
}

// wantShopPictures fails unless the Shop shows Spending with its icon and
// screenshots.
func wantShopPictures(t *testing.T, admin *harness.Client) {
	t.Helper()
	r := admin.Get("/api/v1/shop/" + spendingID)
	wantStatus(t, "Spending's page in the Shop", r, http.StatusOK)
	var shop struct {
		App struct {
			Icon        string   `json:"icon"`
			Screenshots []string `json:"screenshots"`
		} `json:"app"`
	}
	r.JSON(t, &shop)
	if shop.App.Icon == "" || len(shop.App.Screenshots) == 0 {
		t.Fatalf("the Shop shows %+v, want an icon and screenshots", shop.App)
	}
	for _, path := range append(shop.App.Screenshots, shop.App.Icon) {
		picture := admin.Get(path)
		wantStatus(t, path, picture, http.StatusOK)
		if kind := picture.Header.Get("Content-Type"); !strings.HasPrefix(kind, "image/") {
			t.Fatalf("%s is %q, want a picture", path, kind)
		}
	}
}

func TestAUserSignsInThroughTheHubAndStaysSignedIn(t *testing.T) {
	t.Parallel()
	hub, admin := spendingHub(t, spendingImages(t).quick)
	installSpending(t, admin)
	inviteUser(t, hub, admin, "bo")

	// A browser not signed in to the Hub is asked to sign in there first,
	// then lands on the page it opened.
	browser := hub.Client(t)
	request := openSpending(t, browser, "/?from=bookmark")
	wantError(t, "continuing before signing in to the Hub", appSignIn(browser, request),
		http.StatusUnauthorized, "not_signed_in")
	signInToHub(t, browser, "bo")
	page, at := continueToSpending(t, browser, request)
	if page.StatusCode != http.StatusOK || at.String() != spendingURL+"/?from=bookmark" {
		t.Fatalf("signing in ended at %s with %s, want %s/?from=bookmark", at, page.Status, spendingURL)
	}
	wantOpen(t, "bo's page", browser, page, "bo")

	// Twice, as the Hub's refresh tokens work once.
	for range 2 {
		time.Sleep(pastAccessToken)
		wantOpen(t, "bo's page once the session needs renewal", browser, page, "bo")
	}
}

func TestRestrictionShutsOutAnOpenSession(t *testing.T) {
	t.Parallel()
	hub, admin := spendingHub(t, spendingImages(t).quick)
	installSpending(t, admin)
	bo := inviteUser(t, hub, admin, "bo")
	page := signInToSpending(t, bo)
	open := wantOpen(t, "bo's page", bo, page, "bo")

	wantStatus(t, "restricting Spending to ana", admin.Do(http.MethodPut, "/api/v1/apps/"+spendingID+"/restriction",
		map[string]any{"restricted": true, "users": []string{"ana"}}), http.StatusOK)

	// The open page is sent away by itself, and its session is gone.
	open.next(t, "redirect", 30*time.Second)
	wantShutOut(t, "restricted bo's page connecting again", bo, page)
	// Loading it again sends bo to the Hub, which refuses.
	wantError(t, "restricted bo signing in again", appSignIn(bo, openSpending(t, bo, "/")),
		http.StatusForbidden, "app_not_allowed")
}

func TestSpendingVerifiesAndConfirmsARealUserDeletionNotice(t *testing.T) {
	t.Parallel()
	hub, admin := spendingHub(t, spendingImages(t).quick,
		harness.WithEnv("OLLINONE_USER_DELETION_GRACE", "2s"),
		harness.WithEnv("OLLINONE_CHECK_INTERVAL", "1s"),
		harness.WithEnv("OLLINONE_NOTICE_RETRY_MIN", "1s"),
	)
	installSpending(t, admin)
	bo := inviteUser(t, hub, admin, "bo")
	page := signInToSpending(t, bo)

	// Notices the Hub didn't sign are refused.
	forged := map[string]any{"id": "user.deleted/forged", "type": "user.deleted", "app": spendingID, "subject": "2"}
	outsider := hub.Client(t)
	wantStatus(t, "an unsigned Notice", outsider.DoURL(http.MethodPost, spendingURL+"/ollinone/notices", forged),
		http.StatusUnauthorized)
	wantStatus(t, "a Notice with a bad signature", outsider.DoURLWithHeaders(http.MethodPost, spendingURL+"/ollinone/notices",
		forged, http.Header{"OllinOne-Signature": {strings.Repeat("A", 86) + "=="}}), http.StatusUnauthorized)

	del := admin.Do(http.MethodDelete, "/api/v1/users/bo", nil)
	wantStatus(t, "deleting bo", del, http.StatusAccepted)
	var deletion struct {
		ID string `json:"id"`
	}
	del.JSON(t, &deletion)

	eventually(t, 2*time.Minute, "Spending confirming bo's User Deletion", func() string {
		r := admin.Get("/api/v1/user-deletions")
		wantStatus(t, "listing User Deletions", r, http.StatusOK)
		var list struct {
			Deletions []struct {
				ID       string `json:"id"`
				Complete bool   `json:"complete"`
				Apps     []struct {
					ID          string     `json:"id"`
					Attempts    int        `json:"attempts"`
					LastError   string     `json:"lastError"`
					ConfirmedAt *time.Time `json:"confirmedAt"`
				} `json:"apps"`
			} `json:"deletions"`
		}
		r.JSON(t, &list)
		for _, d := range list.Deletions {
			if d.ID != deletion.ID {
				continue
			}
			for _, a := range d.Apps {
				if a.ID != spendingID {
					continue
				}
				if a.ConfirmedAt != nil && d.Complete {
					return ""
				}
				return fmt.Sprintf("not confirmed yet (attempts %d, last error %q)", a.Attempts, a.LastError)
			}
			return "Spending is not among the deletion's Apps"
		}
		return "the deletion is not listed"
	})

	time.Sleep(pastAccessToken)
	wantShutOut(t, "deleted bo's page", bo, page)
}

// bo's session outlives an Uninstall and a reinstall. That takes both the row
// in Spending's database (App Data) and the cookie's signature, whose key is
// derived from the App's secret. The release image, because its session is
// good for 15 minutes without asking the Hub, which forgets it.
func TestUninstallAndReinstallKeepAppDataAndTheSecret(t *testing.T) {
	t.Parallel()
	hub, admin := spendingHub(t, spendingImages(t).release)
	installSpending(t, admin)
	bo := inviteUser(t, hub, admin, "bo")
	page := signInToSpending(t, bo)
	wantOpen(t, "bo's page", bo, page, "bo")

	uninstallSpending(t, admin)
	kept := keptData(t, admin)
	if len(kept) != 1 || kept[0].AppID != spendingID || kept[0].Bytes == nil || *kept[0].Bytes <= 0 || kept[0].UninstalledAt == nil {
		t.Fatalf("kept App Data after Uninstall = %+v, want Spending's", kept)
	}

	// Spending starts on the kept data: its migrations run again on it.
	installSpending(t, admin)
	if kept := keptData(t, admin); len(kept) != 0 {
		t.Fatalf("kept App Data listed after reinstalling: %+v", kept)
	}
	wantOpen(t, "bo's page after reinstalling", bo, page, "bo")

	again := hub.Client(t)
	signInToHub(t, again, "bo")
	wantOpen(t, "bo signing in anew after reinstalling", again, signInToSpending(t, again), "bo")
}

type keptApp struct {
	AppID         string     `json:"appId"`
	UninstalledAt *time.Time `json:"uninstalledAt"`
	Bytes         *int64     `json:"bytes"`
}

func keptData(t *testing.T, admin *harness.Client) []keptApp {
	t.Helper()
	r := admin.Get("/api/v1/kept-data")
	wantStatus(t, "listing kept App Data", r, http.StatusOK)
	var out struct {
		KeptData []keptApp `json:"keptData"`
	}
	r.JSON(t, &out)
	return out.KeptData
}
