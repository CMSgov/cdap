package etl

import "github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"

type EtlParam struct {
	Name  string `json:"name" binding:"required"`
	Value any    `json:"value" binding:"required"`
	Type  string `json:"type" binding:"required,oneof=int float text array object"`
}
type RunEtlBody struct {
	App                    types.App
	ConsolidationTimeframe string     `json:"consolidation_timeframe" binding:"required,oneof=daily monthly yearly full"`
	Destination            string     `json:"destination" binding:"required,oneof=summary csv"`
	Name                   string     `json:"name" binding:"required"`
	Year                   int        `json:"year" binding:"omitempty,gte=2000"`
	Month                  int        `json:"month" binding:"omitempty,gte=1,lte=12"`
	Day                    int        `json:"day" binding:"omitempty,gte=1,lte=31"`
	Params                 []EtlParam `json:"params" binding:"omitempty"`
}
