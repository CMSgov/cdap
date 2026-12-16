package etl

import (
	"database/sql"
	"encoding/csv"
	"errors"
	"fmt"
	"os"
	"slices"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/base"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/embedfs"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"github.com/elliotchance/orderedmap/v3"
	"go.uber.org/zap"
)

func RunAndWriteEtl(m *metabase.Metabase, etlb RunEtlBody) (int, error) {
	var er types.EtlRow
	row := metabase.QueryRow(m,
		embedfs.EmbeddedEndpoints.GetOrPanic("read_etl"),
		[]embedfs.EmbeddedParam{
			{Name: "name", Value: etlb.Name, Type: embedfs.EmbeddedString},
		})
	if row.Err() != nil {
		return -1, fmt.Errorf("RAIE read_etl row.Err: %s", row.Err().Error())
	}
	scanErr := row.Scan(&er.Name, &er.Language, &er.Destination, &er.Body)
	if scanErr != nil {
		return -1, fmt.Errorf("RAIE read_etl scan.Err: %s", scanErr.Error())
	}

	// Now, we have the ETL. Run it.
	var output []types.M
	var err error
	output, err = RunAndReturnRows(m, etlb, er)
	if err != nil {
		return -1, fmt.Errorf("RAIE RaRR: %s", err.Error())
	}

	return OUTPUT_FUNCS[er.Destination](m, output, etlb)
}

var OUTPUT_FUNCS = map[string]func(*metabase.Metabase, []types.M, RunEtlBody) (int, error){
	"summary": insertEtlSummaryRows,
	"csv":     writeEtlCsvRows,
}

func insertEtlSummaryRows(m *metabase.Metabase, output []types.M, etlb RunEtlBody) (int, error) {
	// Write the rows back to the summary table.
	m.Lock("insertEtlSummaryRows")
	defer m.Unlock("insertEtlSummaryRows")
	for _, summary := range output {
		date, ok := summary.Get("date")
		if !ok {
			return -1, fmt.Errorf("missing date")
		}
		operation, ok := summary.Get("operation")
		if !ok {
			return -1, fmt.Errorf("missing operation")
		}
		tags, ok := summary.Get("tags")
		if !ok {
			return -1, fmt.Errorf("missing tags")
		}
		data, ok := summary.Get("data")
		if !ok {
			return -1, fmt.Errorf("missing data")
		}

		_, err := metabase.ExecNoLock(m,
			embedfs.EmbeddedEndpoints.GetOrPanic("create_summary"),
			[]embedfs.EmbeddedParam{
				{Name: "date", Value: date, Type: embedfs.EmbeddedString},
				{Name: "key_id", Value: etlb.App.KeyId, Type: embedfs.EmbeddedString},
				{Name: "operation", Value: operation, Type: embedfs.EmbeddedString},
				{Name: "tags", Value: tags, Type: embedfs.EmbeddedJson},
				{Name: "data", Value: data, Type: embedfs.EmbeddedJson},
			})
		if err != nil {
			return -1, fmt.Errorf("RAIE ENL: %s", err.Error())
		}
	}

	return len(output), nil
}

func writeEtlCsvRows(m *metabase.Metabase, output []types.M, etlb RunEtlBody) (int, error) {
	// TODO could probably use more validation
	csvFullPath := m.MakeDestinationFilename("csv", etlb.Name)

	file, err := os.Create(csvFullPath)
	if err != nil {
		return -1, fmt.Errorf("could not create CSV: %s", csvFullPath)
	}
	defer file.Close()

	writer := csv.NewWriter(file)
	defer writer.Flush()

	if len(output) > 0 {
		columns := slices.Collect(output[0].Keys())

		err := writer.Write(columns)
		if err != nil {
			return -1, fmt.Errorf("could not write columns: %s", columns)
		}

		for _, row := range output {
			csvRow := make([]string, row.Len())

			for i, k := range columns {
				v, ok := row.Get(k)
				if !ok {
					return -1, fmt.Errorf("missing key %s in row", k)
				}
				if v == nil {
					csvRow[i] = ""
				} else {
					csvRow[i] = fmt.Sprintf("%v", v)
				}
			}

			err := writer.Write(csvRow)
			if err != nil {
				return -1, fmt.Errorf("could not write row: %s", row)
			}
		}
	}

	return len(output), nil
}

func userTypeToInternalType(t string) embedfs.EmbeddedParamType {
	switch t {
	case "int":
		return embedfs.EmbeddedInt64
	case "float":
		panic("float not handled")
	case "text":
		return embedfs.EmbeddedString
	case "array":
		return embedfs.EmbeddedJson
	case "object":
		return embedfs.EmbeddedJson
	default:
		panic("unknown type from user; should not get here")
	}
}

func RunAndReturnRows(m *metabase.Metabase, etlb RunEtlBody, row types.EtlRow) ([]types.M, error) {
	// Run the ETL
	// Add another "no insert, delete, update" check here, for thoroughness
	if row.Language == "sql" {
		if !base.CheckSqlIsClean(row.Body) {
			return nil, errors.New("sql contains insert/delete/update")
		}
	}

	var params = make([]embedfs.EmbeddedParam, 0)
	// The user passed in params. We need them in a different data structure.
	for _, p := range etlb.Params {
		params = append(params, embedfs.EmbeddedParam{
			Name:  p.Name,
			Value: p.Value,
			Type:  userTypeToInternalType(p.Type),
		})
	}

	var erunres []types.M
	switch row.Language {
	case "sql":
		rows, err := metabase.Query(m, row.Body, params)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		erunres, err = scanRowsToMaps(rows)
		if err != nil {
			zap.L().Info("error scanning rows to map", zap.Error(err))
			return nil, err
		}
	case "starlark":
		var err error
		erunres, err = RunStarlark(m, etlb, row)
		if err != nil {
			return nil, err
		}
	}

	return erunres, nil
}

// From
// https://kylewbanks.com/blog/query-result-to-map-in-golang
func scanRowsToMaps(rows *sql.Rows) ([]types.M, error) {
	cols, err := rows.Columns()
	if err != nil {
		return nil, err
	}

	var results []types.M

	for rows.Next() {
		values := make([]any, len(cols))
		valuePtrs := make([]any, len(cols))
		for i := range cols {
			valuePtrs[i] = &values[i]
		}
		if err := rows.Scan(valuePtrs...); err != nil {
			return nil, err
		}
		rowMap := orderedmap.NewOrderedMapWithCapacity[string, any](len(cols))
		for i, colName := range cols {
			val := values[i]
			if b, ok := val.([]byte); ok {
				rowMap.Set(colName, string(b))
			} else {
				rowMap.Set(colName, val)
			}
		}
		results = append(results, rowMap)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return results, nil
}
