package main

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"

	"tailscale.com/client/tailscale/apitype"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
)

func TestOwnerOnly(t *testing.T) {
	st := &ipnstate.Status{BackendState: "Running", Self: &ipnstate.PeerStatus{UserID: 42}}
	who := &apitype.WhoIsResponse{Node: &tailcfg.Node{User: 42}, UserProfile: &tailcfg.UserProfile{ID: 42}}
	if !sameOwner(st, who) || sameOwner(st, nil) || sameOwner(nil, who) {
		t.Fatal("owner")
	}
	who.Node.Tags = []string{"tag:gateway"}
	if sameOwner(st, who) {
		t.Fatal("tagged")
	}
	who.Node.Tags = nil
	who.Node.User = 5
	if sameOwner(st, who) {
		t.Fatal("other user")
	}
	who.Node.User = 42
	st.BackendState = "NeedsLogin"
	if sameOwner(st, who) {
		t.Fatal("logged out")
	}
}
func TestScopedTunnel(t *testing.T) {
	suffix := "example.ts.net"
	if !allowed("office.example.ts.net:443", suffix) {
		t.Fatal("peer rejected")
	}
	for _, bad := range []string{"127.0.0.1:443", "office.example.ts.net:22", "office.other.ts.net:443", "office.example.ts.net.evil:443", "@.example.ts.net:443", "a.b.example.ts.net:443", "office.example.ts.net"} {
		if allowed(bad, suffix) {
			t.Fatal(bad)
		}
	}
	h := tunnel("Basic private", func(context.Context) string { return suffix }, func(context.Context, string, string) (net.Conn, error) { t.Fatal("unexpected dial"); return nil, nil })
	for _, target := range []string{"office.example.ts.net:443", "elsewhere.test:443"} {
		r := httptest.NewRequest("CONNECT", target, nil)
		if target == "elsewhere.test:443" {
			r.Header.Set("Proxy-Authorization", "Basic private")
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != http.StatusForbidden {
			t.Fatal(w.Code)
		}
	}
}
