package core

import (
	"context"
	"encoding/json"
	"net/netip"
	"os"
	"testing"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	P "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const routeProfile = `profile: {store-selected: false}
proxy-providers:
  nodes:
    type: inline
    payload:
      - {name: US-a, type: socks5, server: 192.0.2.1, port: 1080}
      - {name: US-b, type: socks5, server: 192.0.2.2, port: 1080}
proxy-groups:
  - {name: USA, type: url-test, use: [nodes], lazy: true}
  - {name: Provider, type: select, use: [nodes]}
  - {name: PROXY, type: select, proxies: [USA,Provider]}
  - {name: Gemini, type: select, proxies: [USA,PROXY], include-all-providers: true}
  - {name: Spotify, type: select, proxies: [USA,PROXY], include-all-providers: true}
  - {name: ChatGPT, type: select, proxies: [USA,PROXY], include-all-providers: true}
rules: [ "MATCH,PROXY" ]
`

func TestQuickRouteProfile(t *testing.T) {
	raw, err := config.UnmarshalRawConfig([]byte(routeProfile))
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := parseAppConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	get := func(name string) *quickRoute {
		route, ok := adapterAs[*quickRoute](cfg.Proxies[name])
		if !ok {
			t.Fatalf("missing route %q", name)
		}
		return route
	}
	main, gemini, chat := get("PROXY"), get("Gemini"), get("ChatGPT")
	if main.Now() != "USA" {
		t.Fatal(main.Now())
	}
	for group, name := range map[*quickRoute]string{gemini: "US-a", chat: "US-b", main: "US-b", get("Spotify"): "PROXY"} {
		if err := group.Set(name); err != nil {
			t.Fatal(group.Name(), err)
		}
	}
	if gemini.Now() != "US-a" || chat.Now() != "US-b" || groupNow(t, cfg.Proxies["Provider"]) != "US-a" {
		t.Fatal("selectors interfered")
	}
	if get("Spotify").Unwrap(nil, false).Unwrap(nil, false).Name() != "US-b" {
		t.Fatal("inheritance")
	}
	for _, q := range []*quickRoute{main, gemini} {
		q.ForceSet("gone")
		var view struct {
			Now        string
			QuickRoute bool
		}
		data, err := q.MarshalJSON()
		if err != nil || json.Unmarshal(data, &view) != nil || view.Now != "REJECT" || !view.QuickRoute {
			t.Fatalf("snapshot: %s %v", data, err)
		}
		if q.Set("missing") == nil || q.Now() != "REJECT" {
			t.Fatal("invalid selection replaced saved name")
		}
	}
}

func TestQuickRouteUnrelatedProfile(t *testing.T) {
	raw, _ := config.UnmarshalRawConfig([]byte(routeProfile))
	raw.Rule = []string{"MATCH,DIRECT"}
	cfg, err := parseAppConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := adapterAs[*quickRoute](cfg.Proxies["Gemini"]); ok {
		t.Fatal("unrelated profile")
	}
}

type rotatingProvider struct {
	P.ProxyProvider
	version uint32
	members []C.Proxy
}

func (p *rotatingProvider) Version() uint32    { return p.version }
func (p *rotatingProvider) Proxies() []C.Proxy { return p.members }
func (p *rotatingProvider) Touch()             {}

func TestQuickRouteProviderRefresh(t *testing.T) {
	first := namedProxy("first")
	pin := namedProxy("pinned")
	provider := &rotatingProvider{members: []C.Proxy{first}}
	reject := adapter.NewProxy(outbound.NewReject())
	selector, _ := outboundgroup.NewSelector(outboundgroup.GroupCommonOption{Name: "Gemini"}, outboundgroup.SelectorOption{}, reject, []P.ProxyProvider{provider})
	q := &quickRoute{Selector: selector, reject: reject}
	q.ForceSet(pin.Name())
	for _, present := range []bool{false, true, false, true} {
		provider.version++
		provider.members = []C.Proxy{first}
		if present {
			provider.members = append(provider.members, pin)
		}
		if present {
			if q.Unwrap(nil, true) != pin {
				t.Fatal("pin did not return")
			}
			continue
		}
		if q.Unwrap(nil, true) != reject || q.Now() != "REJECT" {
			t.Fatal("failed open")
		}
		m := &C.Metadata{DstIP: netip.MustParseAddr("192.0.2.1"), DstPort: 443}
		tcp, err := q.DialContext(context.Background(), m)
		if err != nil || tcp.Chains()[0] != "REJECT" {
			t.Fatal(err)
		}
		tcp.Close()
		udp, err := q.ListenPacketContext(context.Background(), m)
		if err != nil || udp.Chains()[0] != "REJECT" {
			t.Fatal(err)
		}
		udp.Close()
	}
}

type routeSession struct {
	statistic.Tracker
	chain  C.Chain
	closed bool
}

func (s *routeSession) Info() *statistic.TrackerInfo { return &statistic.TrackerInfo{Chain: s.chain} }
func (s *routeSession) Close() error                 { s.closed = true; return nil }
func TestQuickRouteCloseOnlyMatchingChains(t *testing.T) {
	sessions := []*routeSession{{chain: C.Chain{"US-a", "Gemini"}}, {chain: C.Chain{"US-a", "Spotify"}}, {chain: C.Chain{"Discord", "PROXY"}}, {chain: C.Chain{"DIRECT"}}}
	closeRouteConnections("Gemini", func(visit func(statistic.Tracker) bool) {
		for _, s := range sessions {
			visit(s)
		}
	})
	for i, s := range sessions {
		if s.closed != (i == 0) {
			t.Fatal(s.chain)
		}
	}
}

func TestQuickRouteColdStart(t *testing.T) {
	previous := C.Path.HomeDir()
	C.SetHomeDir(t.TempDir())
	t.Cleanup(func() { C.SetHomeDir(previous) })
	if err := os.WriteFile(runningConfigPath(), []byte(routeProfile), 0600); err != nil {
		t.Fatal(err)
	}
	saved := map[string]string{"Gemini": "removed", "ChatGPT": "US-a", "PROXY": "US-b"}
	for range 2 {
		cfg, err := loadSetupConfig(&SetupParams{SelectedMap: saved})
		if err != nil {
			t.Fatal(err)
		}
		for name, want := range map[string]string{"Gemini": "REJECT", "ChatGPT": "US-a", "PROXY": "US-b", "Spotify": "USA"} {
			if got := groupNow(t, cfg.Proxies[name]); got != want {
				t.Fatalf("%s before activation = %s, want %s", name, got, want)
			}
		}
	}
}
