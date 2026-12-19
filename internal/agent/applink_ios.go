//go:build ios

package agent

import "errors"

// iOS has no desktop Launch Services query available to the Go gateway.
// App-link opening is intentionally reported as unknown; callers may still
// hand the URL to the native iOS opener.
func systemLinkHandler(scheme string) (string, bool, error) {
	return "", false, errors.New("app-link handler lookup unavailable on iOS")
}
