package endpoints

import (
	"context"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/base"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/csp"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/gin-contrib/cors"
	"github.com/gin-contrib/pprof"
	ginzap "github.com/gin-contrib/zap"
	"github.com/gin-gonic/gin"

	"github.com/spf13/viper"
	"go.uber.org/zap"
)

func SetupRouter(params types.ServeParams) (*gin.Engine, []context.CancelFunc) {
	buffer_length := viper.GetInt("buffer.length")
	buffer_flushwaitsec := viper.GetInt("buffer.flushwaitsec")
	log.Printf("buffer length: %d flushwaitsec: %d\n", buffer_length, buffer_flushwaitsec)

	// Build the process network for buffering and
	// saving events that come in via the API
	ch_eb := make(chan types.EventBuffer, 1)
	ch_evt := make(chan *types.Event, 1)

	NUM_CONTEXTS := 2
	ctxes := make([]context.Context, NUM_CONTEXTS)
	cancels := make([]context.CancelFunc, NUM_CONTEXTS)
	for i := range NUM_CONTEXTS {
		ctx, cancel := context.WithCancel(context.Background())
		ctxes[i] = ctx
		cancels[i] = cancel
	}

	go csp.Enqueue(ctxes[0], ch_evt, ch_eb, buffer_length, buffer_flushwaitsec)
	go csp.FlushBuffers(ctxes[1], ch_eb)

	engine := PourGin(ch_evt)

	// If we're in debug mode, include the profiling tools.
	// Note these are wide open. Do not run in production.
	if params.Mode == "debug" {
		pprof.Register(engine, "debug/pprof")
	}

	// Return the context cancelation functions so the serve function
	// can defer their cancelation. Part of leak prevention.
	return engine, cancels
}

func Serve(params types.ServeParams) {
	engine, cancels := SetupRouter(params)
	err := base.SetupValidators()
	if err != nil {
		zap.L().Error("validator setup failure", zap.Error(err))
		panic("could not setup json validators")
	}
	host := viper.GetString("serve.host")
	port := viper.GetString("serve.port")

	// We have some contexts for the channels that handle log events.
	// Those need to be canceled before exiting to prevent leaks.
	// Handle that here before launching the engine.
	for _, cancelFunc := range cancels {
		defer cancelFunc()
	}

	_ = engine.Run(fmt.Sprintf("%s:%s", host, port))
}

func PourGin(ch_evt_out chan<- *types.Event) *gin.Engine {
	router := gin.Default()

	// Adding this will override the default logging in Gin.
	// May be useful to flip entirely to zap.
	// Also https://stackoverflow.com/questions/48780070/disable-request-logging-for-a-particular-go-gin-route
	// gin.DefaultWriter = io.Discard

	// We may want production mode.
	// This is configured via the environment
	if viper.GetString("ginmode") == "release" {
		gin.SetMode(gin.ReleaseMode)
	}

	// See https://gin-gonic.com/en/docs/deployment/
	router.SetTrustedProxies(strings.Split(viper.GetString("proxies"), ","))

	log.Println("Setting default CORS handling")
	router.Use(cors.New(cors.Config{
		AllowMethods:     []string{"PUT", "GET", "POST", "OPTIONS"},
		AllowHeaders:     []string{"Origin", "X-Api-Key"},
		ExposeHeaders:    []string{"Content-Length"},
		AllowAllOrigins:  true,
		AllowCredentials: true,
		MaxAge:           12 * time.Hour,
	}))

	// https://github.com/gin-contrib/zap?tab=readme-ov-file#example
	router.Use(ginzap.Ginzap(zap.L(), time.RFC3339, true))

	apiV1 := router.Group("/v1")

	addMetadataEndpoints(apiV1)
	addLoggingEndpoints(apiV1, ch_evt_out)
	addSummaryEndpoints(apiV1)
	addArchiveEndpoints(apiV1)

	addEtlEndpoints(apiV1)
	// addSequenceEndpoints(apiV1)

	return router
}

// LOGGING ENDPOINTS
func addLoggingEndpoints(rG *gin.RouterGroup, ch_evt_out chan<- *types.Event) {
	// Logging
	auth_logV1 := rG.Group("/")
	permissions := []types.PermissionType{constants.Log}
	auth_logV1.Use(AuthMiddleWare(permissions))
	auth_logV1.POST(LOG_CREATE, LogCreate(ch_evt_out))
}

// METADATA ENDPOINTS
func addMetadataEndpoints(rG *gin.RouterGroup) {
	// The healthcheck is a public endpoint
	rG.GET(METADATA_HEALTH, func(c *gin.Context) {
		StatusOk(c, "healthy")
	})

	// The status endpoint provides server data, and needs a valid key
	// https://github.com/appleboy/gin-status-api
	auth_adminV1 := rG.Group("/")
	permissions := []types.PermissionType{
		constants.Admin,
		constants.Log,
		constants.ReadOnly,
		constants.Test,
	}
	auth_adminV1.Use(AuthMiddleWare(permissions))
	// auth_adminV1.GET(METADATA_STATUS, status.GinHandler)

}

// SUMMARY ENDPOINTS
func addSummaryEndpoints(rG *gin.RouterGroup) {
	auth_adminV1ReadOnly := rG.Group("/")
	auth_adminV1ReadWrite := rG.Group("/")

	permsRO := []types.PermissionType{constants.Admin, constants.ReadOnly, constants.Test}
	permsRW := []types.PermissionType{constants.Admin, constants.Test}
	auth_adminV1ReadOnly.Use(AuthMiddleWare(permsRO))
	auth_adminV1ReadWrite.Use(AuthMiddleWare(permsRW))

	auth_adminV1ReadOnly.POST(SUMMARY_READ, SummaryRead)
	auth_adminV1ReadWrite.POST(SUMMARY_CREATE, SummaryCreate)
}

func addArchiveEndpoints(rG *gin.RouterGroup) {
	auth_adminV1ReadWrite := rG.Group("/")

	permsRW := []types.PermissionType{constants.Admin, constants.Test}
	auth_adminV1ReadWrite.Use(AuthMiddleWare(permsRW))

	auth_adminV1ReadWrite.POST(CONSOLIDATE, Consolidate)
}

// ETL ENDPOINTS
func addEtlEndpoints(rG *gin.RouterGroup) {
	auth_adminV1 := rG.Group("/")
	permissions := []types.PermissionType{constants.Admin, constants.Test}
	auth_adminV1.Use(AuthMiddleWare(permissions))

	auth_adminV1.POST(ETL_CREATE, CreateEtl)
	auth_adminV1.POST(ETL_RUN, RunEtl)
}
