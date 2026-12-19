// Package bridge exposes the native iOS control surface over Magpie.
// It keeps desktop UI, shell execution and subscription discovery out of the
// iOS build, while reusing Magpie's provider, catalog, group and profile core.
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

	"github.com/yetone/magpie/internal/agent"
	"github.com/yetone/magpie/internal/catalog"
	"github.com/yetone/magpie/internal/gateway"
	"github.com/yetone/magpie/internal/profile"
	"github.com/yetone/magpie/internal/provider"
	"github.com/yetone/magpie/internal/settings"
)

// configureStorage prepares Magpie's XDG directories under an iOS app container.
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
	for key, value := range map[string]string{
		"HOME": root, "XDG_CONFIG_HOME": root,
		"XDG_CACHE_HOME": filepath.Join(root, "cache"),
		"XDG_STATE_HOME": filepath.Join(root, "state"),
	} {
		if err := os.Setenv(key, value); err != nil {
			return err
		}
	}
	return nil
}

type providerInput struct {
	Name     string `json:"name"`
	BaseURL  string `json:"baseURL"`
	APIKey   string `json:"apiKey"`
	Protocol string `json:"protocol"`
}
type modelSummary struct {
	ID      string `json:"id"`
	Name    string `json:"name,omitempty"`
	Images  bool   `json:"images,omitempty"`
	Context int    `json:"context,omitempty"`
	Output  int    `json:"output,omitempty"`
}
type providerSummary struct {
	ID       string         `json:"id"`
	Name     string         `json:"name"`
	BaseURL  string         `json:"baseURL"`
	Protocol string         `json:"protocol"`
	Models   []modelSummary `json:"models,omitempty"`
	Fallback []string       `json:"fallback,omitempty"`
	Routing  string         `json:"routing,omitempty"`
	Affinity string         `json:"affinity,omitempty"`
	Off      bool           `json:"off,omitempty"`
}
type groupSummary struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Members []string `json:"members"`
	Routing string   `json:"routing,omitempty"`
	Auto    bool     `json:"auto,omitempty"`
}
type profileSummary struct {
	Name string `json:"name"`
}
type agentSummary struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Wired bool   `json:"wired"`
}
type settingsSummary struct {
	Redact            bool `json:"redact"`
	RedactModel       bool `json:"redactModel"`
	LAN               bool `json:"lan"`
	LocalKey          bool `json:"localKey"`
	MCPTelemetry      bool `json:"mcpTelemetry"`
	AgentTelemetryOff bool `json:"agentTelemetryOff"`
}
type callSummary struct {
	ID       uint64    `json:"id,omitempty"`
	Time     time.Time `json:"time"`
	Agent    string    `json:"agent"`
	Model    string    `json:"model"`
	Provider string    `json:"provider"`
	Status   int       `json:"status"`
	Millis   int64     `json:"ms"`
	Error    string    `json:"error,omitempty"`
	Fallback string    `json:"fallback,omitempty"`
}

type stateData struct {
	sync.Mutex
	name   string
	cancel context.CancelFunc
	done   chan struct{}
	err    error
	server *gateway.Server
}

var state stateData

// Call is the string/JSON entry point exported to Swift by gomobile.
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
	case "models":
		return listModels()
	case "fetchModels":
		return fetchModels(payload)
	case "refreshAllModels":
		return refreshAllModels()
	case "setProviderRoute":
		return setProviderRoute(payload)
	case "groups":
		return listGroups()
	case "saveGroup":
		return saveGroup(payload)
	case "deleteGroup":
		return deleteGroup(payload)
	case "profiles":
		return listProfiles()
	case "profileAction":
		return profileAction(payload)
	case "agents":
		return listAgents()
	case "settings":
		return getSettings()
	case "setSettings":
		return setSettings(payload)
	case "recent":
		return recentCalls()
	default:
		return "", fmt.Errorf("unknown operation %q", operation)
	}
}

func addProvider(payload string) (string, error) {
	var in providerInput
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", fmt.Errorf("invalid provider data: %w", err)
	}
	in.Name, in.BaseURL, in.APIKey, in.Protocol = trim(in.Name), trim(in.BaseURL), trim(in.APIKey), trim(in.Protocol)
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
	return encode(providerSummary{ID: id, Name: in.Name, BaseURL: in.BaseURL, Protocol: in.Protocol})
}

func modelOf(m catalog.Model) modelSummary {
	return modelSummary{ID: m.ID, Name: m.Name, Images: m.Images, Context: m.Context, Output: m.Output}
}
func modelsOf(ms []catalog.Model) []modelSummary {
	out := make([]modelSummary, 0, len(ms))
	for _, m := range ms {
		out = append(out, modelOf(m))
	}
	return out
}
func liveModels(p provider.Provider) []modelSummary {
	ms, _, ok := catalog.Live(p.ID)
	if !ok {
		out := make([]modelSummary, 0, len(p.Models))
		for _, id := range p.Models {
			out = append(out, modelSummary{ID: id})
		}
		return out
	}
	return modelsOf(ms)
}

func listProviders() (string, error) {
	all := provider.All()
	out := make([]providerSummary, 0, len(all))
	for _, p := range all {
		proto, base := "", ""
		if p.Chat != "" {
			proto, base = "chat", p.Chat
		} else if p.Anthropic != "" {
			proto, base = "anthropic", p.Anthropic
		}
		out = append(out, providerSummary{ID: p.ID, Name: p.Name, BaseURL: base, Protocol: proto, Models: liveModels(p), Fallback: p.Fallback, Routing: p.Routing, Affinity: p.Affinity, Off: p.Off})
	}
	b, e := json.Marshal(out)
	return string(b), e
}
func listModels() (string, error) {
	seen := map[string]bool{}
	out := []modelSummary{}
	for _, p := range provider.All() {
		for _, m := range liveModels(p) {
			if !seen[p.ID+"/"+m.ID] {
				seen[p.ID+"/"+m.ID] = true
				m.ID = p.ID + "/" + m.ID
				out = append(out, m)
			}
		}
	}
	for _, g := range provider.Groups() {
		ref := provider.GroupPrefix + g.ID
		if !seen[ref] {
			seen[ref] = true
			out = append(out, modelSummary{ID: ref, Name: g.Name})
		}
	}
	b, e := json.Marshal(out)
	return string(b), e
}
func fetchModels(payload string) (string, error) {
	var in struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	p, err := provider.Find(strings.TrimSpace(in.ID))
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	ms, _, err := p.Refetch(ctx)
	if err != nil {
		return "", fmt.Errorf("fetch models: %w", err)
	}
	return encode(map[string]any{"provider": p.ID, "count": len(ms), "models": modelsOf(ms)})
}
func refreshAllModels() (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	results := []map[string]any{}
	for _, p := range provider.All() {
		if !p.Ready() || p.Off || p.ListsOff() {
			continue
		}
		ms, _, err := p.Refetch(ctx)
		row := map[string]any{"id": p.ID, "count": len(ms)}
		if err != nil {
			row["error"] = err.Error()
		}
		results = append(results, row)
	}
	return encode(results)
}
func setProviderRoute(payload string) (string, error) {
	var in struct {
		ID       string   `json:"id"`
		Fallback []string `json:"fallback"`
		Routing  string   `json:"routing"`
		Affinity string   `json:"affinity"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	p, err := provider.Find(in.ID)
	if err != nil {
		return "", err
	}
	p.Fallback = in.Fallback
	p.Routing = in.Routing
	p.Affinity = in.Affinity
	if err = provider.Save(*p); err != nil {
		return "", err
	}
	return listProviders()
}
func listGroups() (string, error) {
	out := []groupSummary{}
	for _, g := range provider.Groups() {
		out = append(out, groupSummary{ID: g.ID, Name: g.Name, Members: g.Members, Routing: g.Routing, Auto: g.Auto})
	}
	b, e := json.Marshal(out)
	return string(b), e
}
func saveGroup(payload string) (string, error) {
	var in provider.Group
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	if in.ID == "" {
		in.ID = provider.GroupSlug(in.Name)
	}
	if in.Name == "" {
		in.Name = in.ID
	}
	if err := provider.SaveGroup(in); err != nil {
		return "", err
	}
	return listGroups()
}
func deleteGroup(payload string) (string, error) {
	var in struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	if err := provider.DeleteGroup(in.ID); err != nil {
		return "", err
	}
	return listGroups()
}
func listProfiles() (string, error) {
	ps, err := profile.Load()
	if err != nil {
		return "", err
	}
	out := []profileSummary{}
	for n := range ps {
		out = append(out, profileSummary{Name: n})
	}
	return encode(out)
}
func profileAction(payload string) (string, error) {
	var in struct {
		Action, Name, To string `json:"action"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	var err error
	switch in.Action {
	case "save":
		var p profile.Profile
		p, err = profile.Snapshot()
		if err == nil {
			err = profile.Save(in.Name, p)
		}
	case "use":
		ps, e := profile.Load()
		err = e
		if err == nil {
			if p, ok := ps[in.Name]; ok {
				_, err = profile.Apply(p)
			} else {
				err = fmt.Errorf("profile %q not found", in.Name)
			}
		}
	case "delete":
		err = profile.Delete(in.Name)
	case "rename":
		err = profile.Rename(in.Name, in.To)
	default:
		return "", errors.New("unknown profile action")
	}
	if err != nil {
		return "", err
	}
	return listProfiles()
}
func listAgents() (string, error) {
	out := []agentSummary{}
	for _, a := range agent.Detected() {
		out = append(out, agentSummary{ID: a.ID, Name: a.Name, Wired: a.Path != ""})
	}
	return encode(out)
}
func getSettings() (string, error) {
	s := settings.Load()
	return encode(settingsSummary{Redact: s.Redact, RedactModel: s.RedactModel, LAN: s.LAN, LocalKey: s.LocalKey, MCPTelemetry: s.MCPTelemetry, AgentTelemetryOff: s.AgentTelemetryOff})
}
func setSettings(payload string) (string, error) {
	var in settingsSummary
	if err := json.Unmarshal([]byte(payload), &in); err != nil {
		return "", err
	}
	s := settings.Load()
	s.Redact = in.Redact
	s.RedactModel = in.RedactModel
	s.LAN = in.LAN
	s.LocalKey = in.LocalKey
	s.MCPTelemetry = in.MCPTelemetry
	s.AgentTelemetryOff = in.AgentTelemetryOff
	if err := settings.Save(s); err != nil {
		return "", err
	}
	return getSettings()
}
func recentCalls() (string, error) {
	state.Lock()
	srv := state.server
	state.Unlock()
	if srv == nil {
		return "[]", nil
	}
	out := []callSummary{}
	for _, c := range srv.Recent() {
		out = append(out, callSummary{ID: c.ID, Time: c.Time, Agent: c.Agent, Model: c.Model, Provider: c.Provider, Status: c.Status, Millis: c.Millis, Error: c.Error, Fallback: c.Fallback})
	}
	return encode(out)
}
func encode(v any) (string, error) {
	b, err := json.Marshal(v)
	return string(b), err
}

func trim(s string) string { return strings.TrimSpace(s) }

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
	srv := gateway.New()
	state.name, state.cancel, state.done, state.err, state.server = "starting", cancel, done, nil, srv
	state.Unlock()
	go func() {
		err := srv.ListenAndServe(ctx)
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
		state.server = nil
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
		state.server = nil
		state.Unlock()
		if err != nil && !errors.Is(err, context.Canceled) {
			return fmt.Errorf("stop gateway: %w", err)
		}
		return nil
	case <-time.After(5 * time.Second):
		return errors.New("timed out waiting for the gateway to stop")
	}
}
