package endpoints

import (
	"encoding/base64"
	"net/http"
	"testing"
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/consolidate"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/testsupport"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"go.uber.org/goleak"
)

var cett = []struct {
	key    string
	name   string
	sql    string
	status int
	pass   bool
}{
	{"admin", "reject this", "insert into summary reject for keyword", http.StatusBadRequest, false},
	{"admin", "sentinel", "select * from event", http.StatusOK, true},
	{"admin", "sentinel", "replace in place", http.StatusOK, true},
	{"admin", "space in name", "not sql but it does not matter", http.StatusOK, true},
	{"admin", "reject this 2", "update into summary reject for keyword", http.StatusBadRequest, false},
	{"admin", "reject this 3", "delete from summary reject for keyword", http.StatusBadRequest, false},
	{"log", "sentinel", "select * from event reject wrong key", http.StatusUnauthorized, false},
}

func TestCreateEtl(t *testing.T) {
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

	// Create some test DBs
	testsupport.CreateInstanceDbs(t, app, 2, 50)
	// Consolidate them
	err := consolidate.Consolidate(&metabase.DailyParams{
		App:      app,
		YYYYMMDD: types.NewYYYYMMDD().String(),
	})
	if err != nil {
		t.Error(err)
	}

	now := time.Now()
	for ndx, tt := range cett {
		t.Logf("%d | %s", ndx, tt.name)
		encoded := base64.StdEncoding.EncodeToString([]byte(tt.sql))
		body := map[string]any{
			"year":                    now.Year(),
			"month":                   now.Month(),
			"day":                     now.Day(),
			"consolidation_timeframe": "daily",
			"language":                "sql",
			"destination":             "summary",
			"name":                    tt.name,
			"b64":                     encoded,
		}

		_, w := testsupport.TestPost(t, engine, tt.key, "/v1/etl/create", body, tt.status)
		if w.Code > 202 && !tt.pass && w.Code == tt.status {
			// expected failure
		} else if w.Code > 202 {
			t.Error("unexpected failure")
		}
	}
}
