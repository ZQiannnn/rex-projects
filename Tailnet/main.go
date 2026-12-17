// rex-tailnet transports the Rex CLI's TLS stream without terminating TLS.
// One tsnet node handles outbound HTTPS and owner-only inbound WebSockets.
package main

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"syscall"
	"tailscale.com/client/local"
	"tailscale.com/client/tailscale/apitype"
	"tailscale.com/ipn/ipnstate"
	"time"

	"tailscale.com/tsnet"
)

type update struct {
	State string            `json:"state"`
	Login string            `json:"auth_url,omitempty"`
	DNS   string            `json:"dns_name,omitempty"`
	Error string            `json:"error,omitempty"`
	HTTPS map[string]string `json:"https,omitempty"`
	Proxy string            `json:"proxy,omitempty"`
}

func allowed(target, suffix string) bool {
	host, port, err := net.SplitHostPort(target)
	if err != nil || port != "443" || !strings.HasSuffix(suffix, ".ts.net") {
		return false
	}
	label, ok := strings.CutSuffix(strings.ToLower(host), "."+strings.ToLower(suffix))
	if !ok || len(label) < 1 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
		return false
	}
	for _, c := range label {
		if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
			return false
		}
	}
	return true
}

func tunnel(auth string, suffix func(context.Context) string, dial func(context.Context, string, string) (net.Conn, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || subtle.ConstantTimeCompare([]byte(r.Header.Get("Proxy-Authorization")), []byte(auth)) != 1 {
			http.Error(w, "forbidden", 403)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if !allowed(r.Host, suffix(ctx)) {
			http.Error(w, "forbidden", 403)
			return
		}
		peer, err := dial(ctx, "tcp", r.Host)
		if err != nil {
			http.Error(w, "tailnet unavailable", 502)
			return
		}
		defer peer.Close()
		client, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer client.Close()
		if _, err = io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
			return
		}
		go func() { io.Copy(peer, rw.Reader); peer.Close() }()
		io.Copy(client, peer)
	}
}

func sameOwner(st *ipnstate.Status, who *apitype.WhoIsResponse) bool {
	return st != nil && st.BackendState == "Running" && st.Self != nil && !st.Self.IsTagged() &&
		st.Self.UserID != 0 && who != nil && who.Node != nil && len(who.Node.Tags) == 0 &&
		who.Node.User == st.Self.UserID && who.UserProfile != nil && who.UserProfile.ID == st.Self.UserID
}

// Never trust identity headers. Only an authenticated tailnet peer with the
// same untagged owner may reach the local Rex server.
func inbound(lc *local.Client, socket string) http.HandlerFunc {
	rp := httputil.ReverseProxy{
		Rewrite: func(p *httputil.ProxyRequest) {
			p.Out.URL.Scheme = "http"
			p.Out.URL.Host = "localhost"
			p.Out.Host = "localhost"
		},
		Transport: &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, "unix", socket)
		}},
	}
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.Header.Get("Origin") != "" || !strings.EqualFold(r.Header.Get("Upgrade"), "websocket") ||
			!strings.HasPrefix(r.URL.Path, "/api/") {
			http.Error(w, "forbidden", 403)
			return
		}
		st, err := lc.StatusWithoutPeers(r.Context())
		if err != nil {
			http.Error(w, "unavailable", 503)
			return
		}
		who, err := lc.WhoIs(r.Context(), r.RemoteAddr)
		if err != nil || !sameOwner(st, who) {
			http.Error(w, "forbidden", 403)
			return
		}
		rp.ServeHTTP(w, r)
	}
}

type status struct {
	sync.Mutex
	current update
}

func (s *status) set(u update) { s.Lock(); s.current = u; s.Unlock() }
func (s *status) get() update  { s.Lock(); defer s.Unlock(); return s.current }

func monitor(lc *local.Client, state *status, proxy string) {
	var ready string
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		st, err := lc.StatusWithoutPeers(ctx)
		cancel()
		u := update{State: "starting"}
		if err == nil {
			switch st.BackendState {
			case "NeedsLogin":
				u.State = "needs_login"
				u.Login = st.AuthURL
			case "NeedsMachineAuth":
				u.State = "needs_machine_approval"
			case "Running":
				u.State = "running"
				u.Proxy = proxy
				if st.Self != nil {
					u.DNS = strings.TrimSuffix(st.Self.DNSName, ".")
				}
				if u.DNS == "" || !slices.Contains(st.CertDomains, u.DNS) {
					u.Error = "HTTPS certificates are off"
				} else if ready == u.DNS {
					u.HTTPS = map[string]string{"state": "available", "url": "https://" + u.DNS}
				} else {
					state.set(u)
					ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
					_, _, err := lc.CertPair(ctx, u.DNS)
					cancel()
					if err == nil {
						ready = u.DNS
						continue
					}
					u.Error = "HTTPS certificate unavailable"
				}
			}
		}
		state.set(u)
		if u.State == "running" {
			time.Sleep(5 * time.Second)
		} else {
			time.Sleep(time.Second)
		}
	}
}

func serve(dir, host, control string) error {
	lock, err := os.OpenFile(filepath.Join(dir, "projects.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return err
	}
	os.Remove(control)
	admin, err := net.Listen("unix", control)
	if err != nil {
		return err
	}
	defer admin.Close()
	s := &tsnet.Server{Dir: dir, Hostname: host, UserLogf: func(string, ...any) {}}
	if err = s.Start(); err != nil {
		return err
	}
	lc, err := s.LocalClient()
	if err != nil {
		return err
	}
	public, err := s.Listen("tcp", ":443")
	if err != nil {
		return err
	}
	in := http.Server{Handler: inbound(lc, filepath.Join(filepath.Dir(filepath.Dir(dir)), "server.sock")), ReadHeaderTimeout: 10 * time.Second}
	go in.Serve(tls.NewListener(public, &tls.Config{MinVersion: tls.VersionTLS12, GetCertificate: lc.GetCertificate}))
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	token := rand.Text()
	auth := "Basic " + base64.StdEncoding.EncodeToString([]byte("rex:"+token))
	suffix := func(ctx context.Context) string {
		st, err := lc.StatusWithoutPeers(ctx)
		if err != nil || st.CurrentTailnet == nil || st.BackendState != "Running" {
			return ""
		}
		return strings.TrimSuffix(st.CurrentTailnet.MagicDNSSuffix, ".")
	}
	out := http.Server{Handler: tunnel(auth, suffix, s.Dial), ReadHeaderTimeout: 5 * time.Second, MaxHeaderBytes: 8192}
	go out.Serve(ln)
	state := &status{current: update{State: "starting"}}
	go monitor(lc, state, fmt.Sprintf("http://rex:%s@%s", token, ln.Addr()))
	for {
		c, err := admin.Accept()
		if err != nil {
			return err
		}
		c.SetDeadline(time.Now().Add(3 * time.Second))
		var cmd string
		json.NewDecoder(c).Decode(&cmd)
		if cmd == "off" {
			in.Close()
			out.Close()
			s.Close()
			json.NewEncoder(c).Encode(update{State: "disabled"})
			c.Close()
			return nil
		}
		if cmd == "login" && state.get().State == "needs_login" {
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			lc.StartLoginInteractive(ctx)
			cancel()
		}
		json.NewEncoder(c).Encode(state.get())
		c.Close()
	}
}

func request(path, cmd string) bool {
	c, err := net.DialTimeout("unix", path, time.Second)
	if err != nil {
		return false
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(8 * time.Second))
	if err = json.NewEncoder(c).Encode(cmd); err != nil {
		return false
	}
	var u update
	if json.NewDecoder(c).Decode(&u) != nil {
		return false
	}
	json.NewEncoder(os.Stdout).Encode(u)
	return true
}
func main() {
	log.SetOutput(io.Discard)
	if len(os.Args) < 2 {
		os.Exit(2)
	}
	home, err := os.UserHomeDir()
	if err != nil {
		os.Exit(1)
	}
	dir := filepath.Join(home, "Library/Application Support/rex/tsnet/node")
	sock := filepath.Join(dir, "projects.sock")
	cmd := os.Args[1]
	if cmd == "serve" && len(os.Args) == 3 {
		if serve(dir, os.Args[2], sock) != nil {
			os.Exit(1)
		}
		return
	}
	if request(sock, cmd) {
		return
	}
	if cmd == "on" && len(os.Args) == 3 {
		if os.MkdirAll(dir, 0700) != nil || os.Chmod(dir, 0700) != nil {
			os.Exit(1)
		}
		exe, err := os.Executable()
		if err != nil {
			os.Exit(1)
		}
		child := exec.Command(exe, "serve", os.Args[2])
		child.Env = []string{"HOME=" + home, "PATH=/usr/bin:/bin:/usr/sbin:/sbin"}
		child.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
		if child.Start() != nil {
			os.Exit(1)
		}
		for range 50 {
			time.Sleep(100 * time.Millisecond)
			if request(sock, "status") {
				return
			}
		}
		os.Exit(1)
	}
	json.NewEncoder(os.Stdout).Encode(update{State: "disabled"})
}
