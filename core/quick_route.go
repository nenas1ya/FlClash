package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"sync/atomic"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

// A Selector normally falls back to its first member while providers reload.
// Resolve the saved name and the outbound from one snapshot on every dial.
type quickRoute struct {
	*outboundgroup.Selector
	selected   atomic.Pointer[string]
	disableUDP bool
	reject     C.Proxy
	sources    []*outboundgroup.Selector
}

func parseAppConfig(raw *config.RawConfig) (*config.Config, error) {
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	if n := len(raw.Rule); n > 0 && strings.ReplaceAll(raw.Rule[n-1], " ", "") == "MATCH,PROXY" && !raw.Profile.StoreSelected {
		installQuickRoutes(cfg.Proxies, raw.ProxyGroup)
	}
	return withPlatformLimits(cfg), nil
}

func installQuickRoutes(proxies map[string]C.Proxy, groups []map[string]any) {
	main, ok := adapterAs[*outboundgroup.Selector](proxies["PROXY"])
	if !ok {
		return
	}
	var sources []*outboundgroup.Selector
	shared := map[string]bool{}
	for _, p := range main.Proxies() {
		if group, ok := adapterAs[*outboundgroup.Selector](p); ok {
			sources = append(sources, group)
		}
		if p.Type() == C.URLTest {
			shared[p.Name()] = true
		}
	}
	if len(sources) == 0 || len(shared) == 0 {
		return
	}
	selectors := []*outboundgroup.Selector{main}
	for _, name := range []string{"Spotify", "Gemini", "ChatGPT"} {
		s, ok := adapterAs[*outboundgroup.Selector](proxies[name])
		if !ok {
			return
		}
		linked, country := false, false
		for _, p := range s.Proxies() {
			linked = linked || p == proxies["PROXY"]
			country = country || (p.Type() == C.URLTest && shared[p.Name()])
		}
		if !linked || !country {
			return
		}
		selectors = append(selectors, s)
	}
	reject := adapter.NewProxy(outbound.NewReject())
	for _, s := range selectors {
		route := &quickRoute{Selector: s, reject: reject}
		if s == main {
			route.sources = sources
		}
		for _, g := range groups {
			if g["name"] == s.Name() {
				route.disableUDP = fmt.Sprint(g["disable-udp"]) == "true"
			}
		}
		route.ForceSet("")
		proxies[s.Name()].(*adapter.Proxy).ProxyAdapter = route
	}
}

func (q *quickRoute) resolve(name string, touch bool) C.Proxy {
	if name == "" {
		return q.Selector.Unwrap(nil, touch)
	}
	for _, p := range q.GetProxies(touch) {
		if p.Name() == name {
			return p
		}
	}
	// Main can pin a leaf directly without moving a shared provider selector.
	for _, source := range q.sources {
		for _, p := range source.GetProxies(false) {
			if p.Name() == name && p.ProxyInfo().ProviderName != "" && !isProxyGroupType(p.Type()) {
				if touch {
					source.Touch()
				}
				return p
			}
		}
	}
	return nil
}

func (q *quickRoute) Unwrap(_ *C.Metadata, touch bool) C.Proxy {
	if p := q.resolve(*q.selected.Load(), touch); p != nil {
		return p
	}
	return q.reject
}

func (q *quickRoute) Now() string          { return q.Unwrap(nil, false).Name() }
func (q *quickRoute) ForceSet(name string) { q.selected.Store(&name) }
func (q *quickRoute) Set(name string) error {
	if q.resolve(name, false) == nil {
		return errors.New("proxy not exist")
	}
	q.ForceSet(name)
	return nil
}

func (q *quickRoute) SupportUDP() bool                { return !q.disableUDP && q.Unwrap(nil, false).SupportUDP() }
func (q *quickRoute) IsL3Protocol(m *C.Metadata) bool { return q.Unwrap(m, false).IsL3Protocol(m) }

func (q *quickRoute) DialContext(ctx context.Context, m *C.Metadata) (C.Conn, error) {
	conn, err := q.Unwrap(m, true).DialContext(ctx, m)
	if err == nil {
		conn.AppendToChains(q)
	}
	return conn, err
}

func (q *quickRoute) ListenPacketContext(ctx context.Context, m *C.Metadata) (C.PacketConn, error) {
	conn, err := q.Unwrap(m, true).ListenPacketContext(ctx, m)
	if err == nil {
		conn.AppendToChains(q)
	}
	return conn, err
}

func (q *quickRoute) MarshalJSON() ([]byte, error) {
	raw, err := q.Selector.MarshalJSON()
	if err != nil {
		return nil, err
	}
	var view map[string]any
	if err = json.Unmarshal(raw, &view); err != nil {
		return nil, err
	}
	now := q.Now()
	view["now"] = now
	view["quickRoute"] = true
	if len(q.sources) > 0 && now != "REJECT" {
		all := view["all"].([]any)
		if !slices.Contains(all, any(now)) {
			view["all"] = append(all, now)
		}
	}
	return json.Marshal(view)
}

func closeRouteConnections(name string, visit func(func(statistic.Tracker) bool)) {
	visit(func(c statistic.Tracker) bool {
		if slices.Contains(c.Info().Chain, name) {
			_ = c.Close()
		}
		return true
	})
}
