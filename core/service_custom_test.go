package core

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestCustomServiceReachableAndInsecure(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/ok":
			w.WriteHeader(http.StatusOK)
		case "/restricted":
			w.WriteHeader(http.StatusForbidden)
		default:
			w.WriteHeader(http.StatusBadGateway)
		}
	}))
	defer server.Close()

	strict := handleServiceCheck(&ServiceCheckParams{
		Names:   []string{"custom:strict"},
		Timeout: 5000,
		Custom: []CustomServiceTarget{
			{Name: "custom:strict", Url: server.URL + "/ok", Insecure: false},
		},
	})
	if len(strict) != 1 || strict[0].Status != serviceFailed {
		t.Fatalf("strict = %+v, want failed", strict)
	}

	ok := handleServiceCheck(&ServiceCheckParams{
		Names:   []string{"custom:ok", "custom:restricted", "custom:down"},
		Timeout: 5000,
		Custom: []CustomServiceTarget{
			{Name: "custom:ok", Url: server.URL + "/ok", Insecure: true},
			{Name: "custom:restricted", Url: server.URL + "/restricted", Insecure: true},
			{Name: "custom:down", Url: server.URL + "/down", Insecure: true},
		},
	})
	if len(ok) != 3 {
		t.Fatalf("items = %d, want 3", len(ok))
	}
	if ok[0].Status != serviceAvailable || ok[0].Response != nil {
		t.Errorf("ok[0] = %+v", ok[0])
	}
	if ok[1].Status != serviceRestricted {
		t.Errorf("ok[1] = %+v", ok[1])
	}
	if ok[2].Status != serviceUnavailable {
		t.Errorf("ok[2] = %+v", ok[2])
	}
}

func TestCustomServiceWithBodyReturnsRawResponse(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Region", "US")
		w.WriteHeader(http.StatusTeapot)
		_, _ = w.Write([]byte(`{"country":"US"}`))
	}))
	defer server.Close()

	items := handleServiceCheck(&ServiceCheckParams{
		Names:   []string{"custom:script"},
		Timeout: 5000,
		Custom: []CustomServiceTarget{
			{Name: "custom:script", Url: server.URL, WithBody: true},
		},
	})
	if len(items) != 1 {
		t.Fatalf("items = %d, want 1", len(items))
	}
	item := items[0]
	if item.Status != "" {
		t.Fatalf("status = %q, want empty for Dart script evaluation", item.Status)
	}
	if item.Response == nil {
		t.Fatal("response = nil, want populated")
	}
	if item.Response.StatusCode != http.StatusTeapot {
		t.Errorf("statusCode = %d, want %d", item.Response.StatusCode, http.StatusTeapot)
	}
	if item.Response.Body != `{"country":"US"}` {
		t.Errorf("body = %q", item.Response.Body)
	}
	if item.Response.Headers["x-region"] != "US" {
		t.Errorf("headers = %+v", item.Response.Headers)
	}
}

func TestSelectedCheckersForMixesBuiltinAndCustomOrder(t *testing.T) {
	withServiceCheckers(t, stubChecker("google", ServiceCheckItem{Status: serviceAvailable}))

	items := handleServiceCheck(&ServiceCheckParams{
		Names: []string{"custom:one", "google"},
		Custom: []CustomServiceTarget{
			{Name: "custom:one", Url: "https://example.invalid"},
		},
		Timeout: 100,
	})
	if len(items) != 2 || items[0].Name != "custom:one" || items[1].Name != "google" {
		t.Fatalf("items = %+v", items)
	}
}
