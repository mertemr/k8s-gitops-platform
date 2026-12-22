package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestLoadConfig(t *testing.T) {
	for _, tc := range []struct {
		fail    string
		want    int
		wantErr bool
	}{{"", 0, false}, {"0", 0, false}, {"100", 100, false}, {"-1", 0, true}, {"101", 0, true}, {"half", 0, true}} {
		c, err := loadConfig(func(k string) string {
			if k == "FAIL_PERCENT" {
				return tc.fail
			}
			return ""
		})
		if (err != nil) != tc.wantErr || c.failPercent != tc.want {
			t.Errorf("FAIL_PERCENT=%q: got %d, %v", tc.fail, c.failPercent, err)
		}
	}
}

func TestFailuresNeverReachHealthz(t *testing.T) {
	for _, tc := range []struct {
		path string
		roll int
		want int
	}{{"/", 29, 500}, {"/", 30, 200}, {"/healthz", 0, 200}, {"/missing", 99, 404}} {
		h := newHandler(config{failPercent: 30}, func() int { return tc.roll })
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, tc.path, nil))
		if rec.Code != tc.want {
			t.Errorf("GET %s with roll %d: got %d, want %d", tc.path, tc.roll, rec.Code, tc.want)
		}
	}
}
