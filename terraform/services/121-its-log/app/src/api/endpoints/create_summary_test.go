package endpoints

import (
	"net/http"
	"testing"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/consolidate"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/testsupport"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"go.uber.org/goleak"
)

// SummaryCreate
// TODO: These are a handful of happy-path tests.
// We should include some failing tests to exercise error pathways.
var scts = []struct {
	key    string
	path   string
	status int
	data   any
}{
	{
		"admin",
		"/v1/summary/create",
		http.StatusCreated,
		types.M{
			"data":                    42,
			"consolidation_timeframe": "daily",
			"operation":               "just.42",
			"tags":                    []string{"a"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
	},
	// Good call, creates DB
	{
		"admin",
		"/v1/summary/create",
		http.StatusCreated,
		types.M{
			"data":                    types.M{"count": 42},
			"consolidation_timeframe": "daily",
			"operation":               "map.42",
			"tags":                    []string{"a", "b"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
	},
	// Empty object is OK
	{
		"admin",
		"/v1/summary/create",
		http.StatusCreated,
		types.M{
			"data":                    types.M{},
			"consolidation_timeframe": "daily",
			"operation":               "empty.object",
			"tags":                    []string{"x", "y", "z"},
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
		},
	},
}

func TestSummaryCreate(t *testing.T) {
	defer goleak.VerifyNone(t)

	testsupport.SetupTestEnv(t, testsupport.TestStorageHomeDirectory)

	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	for _, cancel := range cancels {
		defer cancel()
	}

	app := types.App{
		AppId: "pupper",
		KeyId: "pupper_create_key_123",
	}

	// Cleanup from other tests
	err := testsupport.CleanupTestDirectory("storage.path", app.AppId)
	if err != nil {
		t.Error(err)
	}
	testsupport.CleanupTestDirectory("archive.path", app.AppId)
	if err != nil {
		t.Error(err)
	}

	// Create some test DBs
	testsupport.CreateInstanceDbs(t, app, 2, 50)
	// Consolidate them
	err = consolidate.Consolidate(&metabase.DailyParams{
		App:      app,
		YYYYMMDD: types.NewYYYYMMDD().String(),
	})
	if err != nil {
		t.Error(err)
	}

	// Now we can test inserting summaries; we have to have daily databases
	// if we're going to insert daily summaries
	for _, tt := range scts {
		_, w := testsupport.TestPost(t, engine, tt.key, tt.path, tt.data, tt.status)
		if w.Code > 202 {
			t.Error("post failed")
		}
	}
}
