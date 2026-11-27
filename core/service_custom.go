package core

import (
	"strings"

	"github.com/metacubex/http"
)

type CustomServiceTarget struct {
	Name     string `json:"name"`
	Url      string `json:"url"`
	Insecure bool   `json:"insecure,omitempty"`
	WithBody bool   `json:"with-body,omitempty"`
}

type CustomProbeResponse struct {
	StatusCode int               `json:"status-code"`
	Url        string            `json:"url"`
	Body       string            `json:"body,omitempty"`
	Headers    map[string]string `json:"headers,omitempty"`
}

func selectedCheckersFor(params *ServiceCheckParams) []serviceChecker {
	if params == nil || len(params.Custom) == 0 {
		var names []string
		if params != nil {
			names = params.Names
		}
		return selectedCheckers(names)
	}
	if len(params.Names) == 0 {
		wanted := make([]serviceChecker, 0, len(serviceCheckers)+len(params.Custom))
		wanted = append(wanted, serviceCheckers...)
		for _, target := range params.Custom {
			wanted = append(wanted, customChecker(target))
		}
		return wanted
	}
	wanted := make([]serviceChecker, 0, len(params.Names))
	for _, name := range params.Names {
		if checker, ok := findBuiltinChecker(name); ok {
			wanted = append(wanted, checker)
			continue
		}
		for _, target := range params.Custom {
			if target.Name == name {
				wanted = append(wanted, customChecker(target))
				break
			}
		}
	}
	return wanted
}

func findBuiltinChecker(name string) (serviceChecker, bool) {
	for _, checker := range serviceCheckers {
		if checker.name == name {
			return checker, true
		}
	}
	return serviceChecker{}, false
}

func customChecker(target CustomServiceTarget) serviceChecker {
	return serviceChecker{
		name: target.Name,
		check: func(env serviceEnv) ServiceCheckItem {
			req := probeRequest{
				method:   http.MethodGet,
				url:      target.Url,
				insecure: target.Insecure,
			}
			if !target.WithBody {
				result := env.send(req)
				item := itemFrom(result)
				if item.Status != "" {
					return item
				}
				item.Status = statusFromCode(result.StatusCode)
				return item
			}
			req.maxBody = serviceHtmlMaxBody
			result := env.send(req)
			item := itemFrom(result)
			if !answered(item, result) {
				return item
			}
			item.Response = &CustomProbeResponse{
				StatusCode: result.StatusCode,
				Url:        result.Url,
				Body:       result.Body,
				Headers:    flattenProbeHeaders(result.header),
			}
			return item
		},
	}
}

func flattenProbeHeaders(header http.Header) map[string]string {
	if len(header) == 0 {
		return nil
	}
	flat := make(map[string]string, len(header))
	for key, values := range header {
		flat[strings.ToLower(key)] = strings.Join(values, ", ")
	}
	return flat
}
