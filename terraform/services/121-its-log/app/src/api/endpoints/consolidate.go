package endpoints

import (
	"errors"
	"fmt"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/base"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/consolidate"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	_ "github.com/duckdb/duckdb-go/v2"
	"github.com/gin-gonic/gin"
)

type ConsolidateBody struct {
	ConsolidationTimeframe string `json:"consolidation_timeframe" binding:"required,oneof=daily monthly yearly full"`
	Year                   int    `json:"year" binding:"omitempty,gte=2000"`
	Month                  int    `json:"month" binding:"omitempty,gte=1,lte=12"`
	Day                    int    `json:"day" binding:"omitempty,gte=1,lte=31"`
}

// Archives from all instances databases and makes consolidates files
func Consolidate(c *gin.Context) {
	var body ConsolidateBody
	var err error
	if err = c.ShouldBindJSON(&body); err != nil {
		BadRequest(c, err, "JSON did not bind")
		return
	}

	// FIXME: this could be at the Gin framework level.
	// validate := setupValidators()
	// if err := validate.Struct(body); err != nil {
	// 	BadRequest(c, err, "json does not validate")
	// 	return
	// }

	app := types.App{
		AppId: base.GetOrPanic(c, constants.ITSLOG_APPID),
		KeyId: base.GetOrPanic(c, constants.ITSLOG_KEYID),
	}

	err = nil
	switch body.ConsolidationTimeframe {
	case "daily":
		if body.Month == 0 || body.Year == 0 || body.Day == 0 {
			BadRequest(c, errors.New("must provide year, month, day"), "missing year, month, or day")
			return
		}
		ymd := fmt.Sprintf("%04d-%02d-%02d", body.Year, body.Month, body.Day)
		err = consolidate.Consolidate(&metabase.DailyParams{
			App:      app,
			YYYYMMDD: ymd,
		})
	case "monthly":
		if body.Month == 0 || body.Year == 0 {
			BadRequest(c, errors.New("must provide month number and year"), "missing month or year")
			return
		}
		err = consolidate.Consolidate(&metabase.MonthlyParams{
			App:         app,
			MonthNumber: body.Month,
			YearNumber:  body.Year,
		})
	case "yearly":
		if body.Year == 0 {
			BadRequest(c, errors.New("must provide year"), "missing year")
			return
		}
		err = consolidate.Consolidate(&metabase.YearlyParams{
			App:        app,
			YearNumber: body.Year,
		})
	case "full":
		err = consolidate.Consolidate(&metabase.FullParams{
			App: app,
		})
	default:
		// Should not get here with validator
		BadRequest(c, errors.New("never this"), "cannot consolidate")
		return
	}
	if err != nil {
		ServerError(c, err, "could not create archive")
		return
	}

	StatusOk(c, "archive created")
}
