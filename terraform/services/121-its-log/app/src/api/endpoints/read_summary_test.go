package endpoints

import (
	"encoding/json"
	"net/http"
	"reflect"
	"slices"
	"testing"
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/consolidate"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/testsupport"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"go.uber.org/goleak"
)

// SummaryRead
// https://pkg.go.dev/encoding/json#Unmarshal
// Note that all numbers come back from JSON unmarshaling as
// float64 values. Therefore, for testing, we need to check that
// we are getting values as floats.
var now = time.Now()

var srts = []struct {
	key      string
	path     string
	status   int
	data     any
	expected any
}{
	// Good call, reads value
	{
		"admin",
		"/v1/summary/read",
		http.StatusOK,
		map[string]any{
			"consolidation_timeframe": "daily",
			"operation":               "just.%",
			"tags":                    []string{"a"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
		float64(42),
	},
	// Returns a 200.
	{
		"admin",
		"/v1/summary/read",
		http.StatusOK,
		map[string]any{
			"consolidation_timeframe": "daily",
			"operation":               "map.42",
			"tags":                    []string{"a"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
		map[string]any{
			"count": float64(42),
		},
	},
	{
		"admin",
		"/v1/summary/read",
		// When we expect no content, the comparison to the
		// expected value will not happen. We check to see that
		// it is specified as `nil`.
		http.StatusBadRequest,
		map[string]any{
			"consolidation_timeframe": "daily",
			"operation":               "map.42",
			"tags":                    "bad-tags",
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
		nil,
	},
	{
		"admin",
		"/v1/summary/read",
		http.StatusOK,
		map[string]any{
			"consolidation_timeframe": "daily",
			"operation":               "map.42",
			"tags":                    []string{"a"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
		map[string]any{
			"count": float64(42),
		},
	},
	{
		"admin",
		"/v1/summary/read",
		http.StatusOK,
		map[string]any{
			"consolidation_timeframe": "daily",
			"language":                "sql",
			"operation":               "empty.object",
			"tags":                    []string{"x", "y", "z"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
		map[string]any{},
	},
}

func createTestDb(t *testing.T, app types.App) {
	// Cleanup from other tests
	err := testsupport.CleanupTestDirectory("storage.path", app.AppId)
	if err != nil {
		t.Error(app, err)
	}
	testsupport.CleanupTestDirectory("archive.path", app.AppId)
	if err != nil {
		t.Error(err)
	}

	testsupport.CreateInstanceDbs(t, app, 2, 50)
	// Consolidate them
	err = consolidate.Consolidate(&metabase.DailyParams{
		App:      app,
		YYYYMMDD: types.NewYYYYMMDD().String(),
	})
	if err != nil {
		t.Error(err)
	}

}

func createSummaries(t *testing.T, engine *gin.Engine) {
	// First, run the table from the create_summary_test.
	// This inserts summaries that can be read back.
	for _, tt := range scts {
		_, w := testsupport.TestPost(t, engine, tt.key, tt.path, tt.data, tt.status)
		if w.Code > 299 {
			t.Error("post failed")
		}
	}
}

func TestSummaryRead(t *testing.T) {
	defer goleak.VerifyNone(t)
	// Create some test DBs
	app := types.App{
		AppId: "pupper",
		KeyId: "pupper_create_key_123",
	}
	createTestDb(t, app)

	testsupport.SetupTestEnv(t, testsupport.TestStorageHomeDirectory)
	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	for _, cancel := range cancels {
		defer cancel()
	}
	createSummaries(t, engine)

	for _, tt := range srts {
		res, w := testsupport.TestPost(t, engine, tt.key, tt.path, tt.data, tt.status)
		if w.Code > 299 {
			if tt.status == w.Code && tt.expected == nil {
				// pass
				continue
			} else {
				t.Error(w.Body)
			}
		}
		if slices.Contains([]int{http.StatusOK}, tt.status) {
			var ret map[string]any
			err := json.Unmarshal(res, &ret)
			if err != nil {
				t.Errorf("could not unmarshal response: %s", res)
			}

			b := reflect.DeepEqual(ret["data"], tt.expected)
			if !b {
				t.Log(ret["data"])
				t.Log(tt.expected)
			}
			assert.True(t, b, "round trip failed")
		} else if slices.Contains([]int{http.StatusNoContent}, tt.status) {
			if tt.expected == nil {
				// StatusNoContent does not include a message body.
				// This is good. We expect the expected value to
				// come through as `nil` in this case.
			} else {
				t.Errorf("got no content, but expected a value")
			}
		} else {
			t.Errorf("should not get here")
		}
	}
}
