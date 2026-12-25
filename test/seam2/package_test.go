//go:build integration

package seam2

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	spendingID = "fyi.ollinone.spending"
	// The Hub's access tokens last 15 minutes. The quick image takes them to
	// last this long, so that a session renews within a test.
	quickAccessToken = 3 * time.Second
	pastAccessToken  = quickAccessToken + time.Second
)

// images are references to Spending's image, pinned by digest.
type images struct {
	// release is the image as it is released.
	release string
	// quick is the same with SPENDING_TEST_ACCESS_TOKEN_SECONDS set.
	quick string
}

var (
	imagesOnce   sync.Once
	built        images
	imagesErr    error
	registryName string
	builtTags    []string
)

// repoRoot is the Spending checkout this file lives in.
func repoRoot() string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", ".."))
}

// spendingImages builds both images, once per test binary.
func spendingImages(t testing.TB) images {
	t.Helper()
	imagesOnce.Do(func() { built, imagesErr = buildSpendingImages() })
	if imagesErr != nil {
		t.Fatalf("building Spending's images: %v", imagesErr)
	}
	return built
}

// buildSpendingImages builds the images for this machine and pushes them to
// a throwaway registry on 127.0.0.1, which gives them the digests an App
// Package needs.
func buildSpendingImages() (images, error) {
	registryName = "spending-seam2-registry-" + randomHex(6)
	if out, err := exec.Command("docker", "run", "--detach", "--name", registryName,
		"--publish", "127.0.0.1::5000", "registry:3").CombinedOutput(); err != nil {
		return images{}, fmt.Errorf("starting a throwaway registry: %v\n%s", err, out)
	}
	out, err := exec.Command("docker", "port", registryName, "5000").Output()
	addr := strings.TrimSpace(strings.SplitN(string(out), "\n", 2)[0])
	if err != nil || addr == "" {
		return images{}, fmt.Errorf("the throwaway registry published no port: %v", err)
	}
	repo := addr + "/ollinone-spending"

	release, err := buildAndPush(repo, "release", "", repoRoot())
	if err != nil {
		return images{}, err
	}
	quick, err := buildAndPush(repo, "quick", fmt.Sprintf(
		"FROM %s:release\nENV SPENDING_TEST_ACCESS_TOKEN_SECONDS=%d\n", repo, int(quickAccessToken.Seconds())), "-")
	return images{release: release, quick: quick}, err
}

// buildAndPush builds from context ("-" for the Dockerfile given alone) and
// returns the image's reference by digest.
//
// Docker Desktop's engine can't reach a registry on the host's 127.0.0.1,
// so the push fails there. With its containerd image store the built image
// already carries the digest, and the Hub skips the pull of an image the
// engine has, so that digest is used instead.
func buildAndPush(repo, tag, dockerfile, context string) (string, error) {
	ref := repo + ":" + tag
	builtTags = append(builtTags, ref)
	build := exec.Command("docker", "build", "--quiet", "--tag", ref, context)
	build.Stdin = strings.NewReader(dockerfile)
	if out, err := build.CombinedOutput(); err != nil {
		return "", fmt.Errorf("docker build: %v\n%s", err, out)
	}

	var pushErr error
	for range 20 {
		out, err := exec.Command("docker", "push", "--quiet", ref).CombinedOutput()
		if err == nil {
			pushErr = nil
			break
		}
		pushErr = fmt.Errorf("docker push: %v\n%s", err, out)
		time.Sleep(300 * time.Millisecond)
	}

	out, err := exec.Command("docker", "image", "inspect", "--format",
		"{{range .RepoDigests}}{{println .}}{{end}}", ref).Output()
	if err != nil {
		return "", fmt.Errorf("inspecting %s: %v", ref, err)
	}
	for _, d := range strings.Fields(string(out)) {
		if strings.HasPrefix(d, repo+"@sha256:") {
			return d, nil
		}
	}
	return "", fmt.Errorf("%s has no digest (on Docker Desktop, turn on the containerd image store): %v", ref, pushErr)
}

func cleanupSpendingImages() {
	for _, tag := range builtTags {
		_ = exec.Command("docker", "image", "rm", "--force", tag).Run()
	}
	if registryName != "" {
		_ = exec.Command("docker", "rm", "--force", "--volumes", registryName).Run()
	}
}

// spendingSource makes a Git repository holding Spending's App Package
// (apps/spending) with image filled in, and returns its .git path
// for harness.WithCommunitySource.
func spendingSource(t testing.TB, image string) string {
	t.Helper()
	// Not t.TempDir: the Hub reads it as another user.
	dir, err := os.MkdirTemp("", "spending-source-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })

	appDir := filepath.Join(dir, "apps", "spending")
	if err := copyDir(filepath.Join(repoRoot(), "apps", "spending"), appDir); err != nil {
		t.Fatalf("copying the App Package: %v", err)
	}
	manifest := filepath.Join(appDir, "ollinone.yaml")
	raw, err := os.ReadFile(manifest)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(manifest, []byte(strings.ReplaceAll(string(raw), "{{IMAGE}}", image)), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{
		{"init", "--quiet", dir},
		{"-C", dir, "add", "-A"},
		// Without maintenance, which would go on in the background while the modes are set.
		{"-C", dir, "-c", "maintenance.auto=false", "-c", "user.name=Spending Tests", "-c", "user.email=tests@ollinone.invalid", "commit", "--quiet", "-m", "Publish Spending"},
	} {
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v\n%s", args, err, out)
		}
	}
	if err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		mode := fs.FileMode(0o644)
		if d.IsDir() {
			mode = 0o755
		}
		return os.Chmod(path, mode)
	}); err != nil {
		t.Fatal(err)
	}
	return filepath.Join(dir, ".git")
}

func copyDir(src, dst string) error {
	return filepath.WalkDir(src, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(src, path)
		if err != nil {
			return err
		}
		target := filepath.Join(dst, rel)
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		b, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		return os.WriteFile(target, b, 0o644)
	})
}

func randomHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}
