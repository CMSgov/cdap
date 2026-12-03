package endpoints

import (
	"net/http"
	"runtime"
	"slices"
	"testing"
	"time"
	"uuid"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/testsupport"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/spf13/viper"
	testify "github.com/stretchr/testify/assert"
	"go.uber.org/goleak"
)

func TestCreateLog(t *testing.T) {
	defer goleak.VerifyNone(t)

	testsupport.SetupTestEnv(t, testsupport.TestStorageHomeDirectory)
	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	for _, cancel := range cancels {
		defer cancel()
	}

	t.Log("goroutines at start:", runtime.NumGoroutine())

	b, w := testsupport.TestPost(t, engine, "log", "/v1/log/create", types.M{"tags": []string{"uno"}}, http.StatusOK)
	t.Log(string(b))
	testify.Equal(t, 200, w.Code)
	// Need to wait for the buffer to flush
	// if we want to see data in a database
	time.Sleep(time.Duration(viper.GetInt(constants.VIPER_BUFFER_FLUSHWAITSEC)+1) * time.Second)
	t.Log("goroutines at end:", runtime.NumGoroutine())
}

func TestCreateManyLogs(t *testing.T) {
	defer goleak.VerifyNone(t)
	testsupport.SetupTestEnv(t, testsupport.TestStorageHomeDirectory)
	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	t.Log("goroutines at start:", runtime.NumGoroutine())
	for range 20 {
		_, w := testsupport.TestPost(t, engine, "log", "/v1/log/create", types.M{"tags": []string{"many"}}, http.StatusOK)
		testify.Equal(t, 200, w.Code)
	}
	// Need to wait for the buffer to flush
	// if we want to see data in a database
	time.Sleep(time.Duration(viper.GetInt(constants.VIPER_BUFFER_FLUSHWAITSEC)+1) * time.Second)
	slices.Reverse(cancels)
	for _, cancel := range cancels {
		cancel()
	}
	t.Log("goroutines at end:", runtime.NumGoroutine())

}

func TestCreateWithClusters(t *testing.T) {
	defer goleak.VerifyNone(t)

	testsupport.SetupTestEnv(t, testsupport.TestStorageHomeDirectory)
	engine, cancels := testsupport.SetupTestRouter(t, SetupRouter)
	for _, cancel := range cancels {
		defer cancel()
	}

	firstCluster := uuid.New().String()
	secondCluster := uuid.New().String()
	for range 5 {
		body := types.M{
			"tags":    []string{"clustered"},
			"cluster": firstCluster,
		}
		_, w := testsupport.TestPost(t, engine, "log", "/v1/log/create", body, http.StatusOK)
		testify.Equal(t, 200, w.Code)
	}
	for i := range 5 {
		body := types.M{
			"tags":    []string{"data'd"},
			"cluster": secondCluster,
			"data":    types.M{"number": i},
		}
		_, w := testsupport.TestPost(t, engine, "log", "/v1/log/create", body, http.StatusOK)
		testify.Equal(t, 200, w.Code)
	}
	// Need to wait for the buffer to flush
	// if we want to see data in a database
	time.Sleep(time.Duration(viper.GetInt(constants.VIPER_BUFFER_FLUSHWAITSEC)+1) * time.Second)
}
