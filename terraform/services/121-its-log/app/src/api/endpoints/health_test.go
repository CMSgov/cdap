package endpoints

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/testsupport"
	testify "github.com/stretchr/testify/assert"
	"go.uber.org/goleak"
)

// health
func TestHealth(t *testing.T) {
	defer goleak.VerifyNone(t)

	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	for _, cancel := range cancels {
		defer cancel()
	}

	w := httptest.NewRecorder()
	req, _ := http.NewRequest("GET", "/v1/health", nil)
	engine.ServeHTTP(w, req)
	testify.Equal(t, 200, w.Code)
}
