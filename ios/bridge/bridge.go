// Package bridge exposes a small native iOS surface over Magpie's gateway.
// It intentionally excludes desktop UI, agent discovery and shell execution.
package bridge

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/yetone/magpie/internal/gateway"
	"github.com/yetone/magpie/internal/provider"
)

// configureStorage prepares Magpie's XDG directories under an iOS app container.
// It must run before any package asks appdir for the user's home/config paths.
func configureStorage(root string) error {
	root = filepath.Clean(strings.TrimSpace(root))
	if !filepath.IsAbs(root) || root == string(filepath.Separator) {
		return errors.New("storage root must be an absolute app-container path")
	}
	for _, dir := range []string{root, filepath.Join(root, "cache"), filepath.Join(root, "state")} {
		if err := os.MkdirAll(dir, 0700); err != nil {
			return fmt.Errorf("create Magpie storage directory: %w", err)
		}
	}
	if err := os.Setenv("HOME", root); err != nil {
		return err
	}
	if err := os.Setenv("XDG_CONFIG_HOME", root); err != nil {
		return err
	}
	if err := os.Setenv("XDG_CACHE_HOME", filepath.Join(root, "cache")); err != nil {
		return err
	}
	if err := os.Setenv("XDG_STATE_HOME", filepath.Join(root, "state")); err != nil {
		return err
	}
	return nil
}

type providerInput struct {
	Name     string `json:"name"`
	BaseURL  string `json:"baseURL"`
	APIKey   string `json:"apiKey"`
	Protocol string `json:"protocol"`
}

type providerSummary struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	BaseURL  string `json:"baseURL"`
	Protocol string `json:"protocol"`
}

var state struct {
	sync.Mutex
	name   string
	cancel context.CancelFunc
	done   chan struct{}
	err    error
}

// Call is the single string-only entry point exposed to Swift by gomobile.
// JSON results deliberately omit API keys and other provider credentials.
func Call(operation, payload string) (string, error) {
	switch operation {
	case "configureStorage":
		return "", configureStorage(payload)
	case "start":
		return "", startGateway()
	case "stop":
		return "", stopGateway()
	case "status":
		state.Lock()
		defer state.Unlock()
		if state.name == "" {
			return "stopped", nil
		}
		return state.name, nil
	case "url":
		return gateway.URL(), nil
	case "providers":
		return listProviders()
	case "addProvider":
		return addProvider(payload)
	default:
		return "", fmt.Errorf("unknown operation %q", operation)
	}
}

func addProvider(payload string) (string, error) {
	var in providerInput
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", fmt.Errorf("invalid provider data: %w", err)
	}
	in.Name, in.BaseURL, in.APIKey = trim(in.Name), trim(in.BaseURL), trim(in.APIKey)
	if in.Name == "" || in.BaseURL == "" || in.APIKey == "" {
		return "", errors.New("provider name, base URL and API key are required")
	}
	p := provider.Provider{Name: in.Name, Key: in.APIKey, BaseAPI: in.Protocol}
	switch in.Protocol {
	case "chat":
		p.Chat = in.BaseURL
	case "anthropic":
		p.Anthropic = in.BaseURL
	default:
		return "", errors.New("supported protocols are chat and anthropic")
	}
	id, err := provider.Add(p)
	if err != nil {
		return "", fmt.Errorf("add provider: %w", err)
	}
	b, _ := json.Marshal(providerSummary{ID: id, Name: in.Name, BaseURL: in.BaseURL, Protocol: in.Protocol})
	return string(b), nil
}

func listProviders() (string, error) {
	all := provider.All()
	out := make([]providerSummary, 0, len(all))
	for _, p := range all {
		protocol, base := "", ""
		if p.Chat != "" {
			protocol, base = "chat", p.Chat
		} else if p.Anthropic != "" {
			protocol, base = "anthropic", p.Anthropic
		}
		out = append(out, providerSummary{ID: p.ID, Name: p.Name, BaseURL: base, Protocol: protocol})
	}
	b, err := json.Marshal(out)
	return string(b), err
}

func trim(s string) string {
	return strings.TrimSpace(s)
}

func startGateway() error {
	state.Lock()
	switch state.name {
	case "starting", "running":
		state.Unlock()
		return nil
	case "stopping":
		state.Unlock()
		return errors.New("gateway is still stopping")
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	state.name, state.cancel, state.done, state.err = "starting", cancel, done, nil
	server := gateway.New()
	state.Unlock()

	go func() {
		err := server.ListenAndServe(ctx)
		state.Lock()
		state.err = err
		if state.done == done {
			state.name = "stopped"
			state.cancel = nil
		}
		close(done)
		state.Unlock()
	}()

	deadline := time.NewTimer(15 * time.Second)
	defer deadline.Stop()
	tick := time.NewTicker(100 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-done:
			state.Lock()
			err := state.err
			state.Unlock()
			if err == nil || errors.Is(err, context.Canceled) {
				return errors.New("gateway stopped before becoming ready")
			}
			return fmt.Errorf("start gateway: %w", err)
		case <-tick.C:
			served := gateway.ServedBy()
			if served.Running && served.Pid == os.Getpid() {
				state.Lock()
				if state.done == done {
					state.name = "running"
				}
				state.Unlock()
				return nil
			}
		case <-deadline.C:
			state.Lock()
			if state.done == done {
				state.name = "stopping"
			}
			state.Unlock()
			cancel()
			return errors.New("timed out waiting for the local gateway")
		}
	}
}

func stopGateway() error {
	state.Lock()
	if state.cancel == nil {
		state.name = "stopped"
		state.Unlock()
		return nil
	}
	cancel, done := state.cancel, state.done
	state.name = "stopping"
	state.Unlock()
	cancel()
	select {
	case <-done:
		state.Lock()
		err := state.err
		state.Unlock()
		if err != nil && !errors.Is(err, context.Canceled) {
			return fmt.Errorf("stop gateway: %w", err)
		}
		return nil
	case <-time.After(5 * time.Second):
		return errors.New("timed out waiting for the gateway to stop")
	}
}
