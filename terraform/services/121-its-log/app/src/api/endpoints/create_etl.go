package endpoints

import (
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/base"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/embedfs"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/gin-gonic/gin"
	"go.uber.org/zap"
)

type CreateETLPostBody struct {
	B64                    string `json:"b64" binding:"required,validateB64"`
	ConsolidationTimeframe string `json:"consolidation_timeframe" binding:"required,oneof=daily monthly yearly full"`
	Language               string `json:"language" binding:"required,oneof=sql starlark"`
	Destination            string `json:"destination" binding:"required,oneof=summary csv"`
	Name                   string `json:"name" binding:"required"`
	Year                   int    `json:"year" binding:"omitempty,gte=2000"`
	Month                  int    `json:"month" binding:"omitempty,gte=1,lte=12"`
	Day                    int    `json:"day" binding:"omitempty,gte=1,lte=31"`
}

func CreateEtl(c *gin.Context) {

	var body CreateETLPostBody
	// Call ShouldBindJSON to bind the incoming JSON to the newItem struct
	if err := c.ShouldBindJSON(&body); err != nil {
		// If an error occurs (e.g., invalid JSON, missing required fields),
		// return a 400 Bad Request error
		c.JSON(http.StatusBadRequest, gin.H{"status": "error", "message": fmt.Sprintf("should bind: %s", err.Error())})
		return
	}

	// We want cross-field validation here instead of this case statement.
	switch body.ConsolidationTimeframe {
	case "daily":
		if body.Year == 0 || body.Month == 0 || body.Day == 0 {
			BadRequest(c, errors.New("missing data"), "must have year/month/day")
			return
		}
	case "monthly":
		if body.Year == 0 || body.Month == 0 {
			BadRequest(c, errors.New("missing data"), "must have year/month")
			return
		}
	case "yearly":
		if body.Year == 0 {
			BadRequest(c, errors.New("missing data"), "must have year")
			return
		}
	}

	// We need the AppId and KeyId, which the middleware attached
	app := types.App{
		AppId: base.GetOrPanic(c, constants.ITSLOG_APPID),
		KeyId: base.GetOrPanic(c, constants.ITSLOG_KEYID),
	}

	// And, pad it. DuckDB is very particular about its Base64 values.
	etl := padToMod4(body.B64)
	// If this is SQL, make sure it is clean.
	if body.Language == "sql" {
		isClean := base.CheckB64SqlIsClean(etl)
		if !isClean {
			BadRequest(c, errors.New("SQL contains INSERT, UPDATE, or DELETE"), "cannot modify DB in ETLs")
			return
		}
	}

	mp, err := getSummaryDbSetupParams(app, body.ConsolidationTimeframe, body.Year, body.Month, body.Day)
	if err != nil {
		BadRequest(c, err, "cannot set up database params")
		return
	}
	destination, err := getSummaryDB(mp)
	if err != nil {
		BadRequest(c, err, "cannot set up database")
		return
	}
	defer destination.Close()
	err = destination.Open(metabase.OpenExistingOnly)
	if err != nil {
		BadRequest(c, err, "cannot open database")
		return
	}

	// Run the code to insert the ETL into the database
	_, err = metabase.Exec(destination,
		embedfs.EmbeddedEndpoints.GetOrPanic("create_etl"),
		[]embedfs.EmbeddedParam{
			{Name: "key_id", Value: app.KeyId, Type: embedfs.EmbeddedString},
			{Name: "language", Value: body.Language, Type: embedfs.EmbeddedString},
			{Name: "destination", Value: body.Destination, Type: embedfs.EmbeddedString},
			{Name: "name", Value: body.Name, Type: embedfs.EmbeddedString},
			{Name: "body", Value: etl, Type: embedfs.EmbeddedString},
		})
	if err != nil {
		zap.L().Error("etl save error", zap.Error(err))
		ServerError(c, err, "could not save etl step")
		return
	}

	StatusOk(c, "etl created")
}

func padToMod4(toPad string) string {
	// DuckDB wants Base64 values padded to mod(len, 4).
	// We'll make sure the padding is right, even though the client
	// should do this work.
	etl := strings.ReplaceAll(toPad, "=", "")
	offset := len(etl) % 4
	if offset != 0 {
		for range 4 - offset {
			etl += "="
		}
	}
	return etl
}
