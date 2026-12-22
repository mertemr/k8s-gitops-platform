// Command app is the example service the platform deploys. It reports its version and
// environment, and can be told to fail a share of its requests. The health endpoint stays
// green while it does: a bad release that passes its probes is what the canary must catch.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math/rand/v2"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

type config struct {
	port        string
	environment string
	failPercent int
}

func loadConfig(getenv func(string) string) (config, error) {
	c := config{port: getenv("PORT"), environment: getenv("APP_ENV")}
	if c.port == "" {
		c.port = "8080"
	}
	if c.environment == "" {
		c.environment = "unknown"
	}
	if v := getenv("FAIL_PERCENT"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 0 || n > 100 {
			return config{}, fmt.Errorf("FAIL_PERCENT must be 0 to 100, got %q", v)
		}
		c.failPercent = n
	}
	return c, nil
}

// newHandler takes roll, which returns 0 to 99, so tests can decide which requests fail.
func newHandler(c config, roll func() int) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, _ *http.Request) {
		status := http.StatusOK
		if roll() < c.failPercent {
			status = http.StatusInternalServerError
		}
		writeJSON(w, status, map[string]string{
			"service":     "example-app",
			"version":     version,
			"environment": c.environment,
		})
	})
	return mux
}

func writeJSON(w http.ResponseWriter, status int, v map[string]string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	c, err := loadConfig(os.Getenv)
	if err != nil {
		logger.Error("invalid configuration", "error", err)
		os.Exit(1)
	}

	srv := &http.Server{
		Addr:              ":" + c.port,
		Handler:           newHandler(c, func() int { return rand.IntN(100) }),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()

	go func() {
		logger.Info("listening", "port", c.port, "version", version, "environment", c.environment)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("server failed", "error", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("shutdown failed", "error", err)
		os.Exit(1)
	}
}
