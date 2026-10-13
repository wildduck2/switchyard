# the service, status, as the brief gives it: main.go and go.mod in /home/learner/lab/release/app
mkdir -p /home/learner/lab/release/app
cat > /home/learner/lab/release/app/main.go <<'EOF'
package main

import (
	"context"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// set by the build: -ldflags "-X main.version=2 -X main.healthy=false"
var (
	version = "dev"
	healthy = "true"
)

func main() {
	check := flag.Bool("check", false, "ask /health once and exit 0 if it answers 200")
	flag.Parse()
	if *check {
		c := http.Client{Timeout: 2 * time.Second}
		r, err := c.Get("http://127.0.0.1:8080/health")
		if err != nil || r.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		return
	}

	host, _ := os.Hostname()
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "release %s from %s\n", version, host)
	})
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		if healthy != "true" {
			http.Error(w, "unhealthy", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	srv := &http.Server{Addr: ":8080", Handler: mux}

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	done := make(chan struct{})
	go func() {
		<-stop
		// stop listening, and give the requests in flight up to 5 seconds to finish
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		srv.Shutdown(ctx)
		close(done)
	}()
	fmt.Printf("release %s listening on :8080\n", version)
	if err := srv.ListenAndServe(); err != http.ErrServerClosed {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	<-done
	fmt.Println("stopped")
}
EOF
printf 'module status\n\ngo 1.27\n' > /home/learner/lab/release/app/go.mod
