package consolidate

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"go.uber.org/zap"
)

func Consolidate(cp metabase.MetaParams) error {
	// Make sure we're going to match some files.
	count := countFiles(cp.Glob())
	if count < 1 {
		msg := "no databases match those parameters; perhaps you need to generate dailys first?"
		zap.L().Error(msg, zap.String("glob", cp.Glob()))
		return errors.New(msg)
	}

	// Get an in-memory database to attach things to.
	inMem, err := GetInMemoryDB()
	if err != nil {
		return err
	}
	defer inMem.Close()

	// The destination will depend on the kind of consolidation source
	// we are dealing with.
	var destination *metabase.Metabase
	switch cp := cp.(type) {
	case *metabase.DailyParams:
		// We are consolidating instances into a daily DB.
		destination, err = metabase.NewDailyDatabase(cp)
	case *metabase.MonthlyParams:
		destination, err = metabase.NewMonthlyDatabase(cp)
	case *metabase.YearlyParams:
		destination, err = metabase.NewYearlyDatabase(cp)
	case *metabase.FullParams:
		destination, err = metabase.NewFullDatabase(cp)
	default:
		return errors.New("cannot consolidation unknown type")
	}
	if err != nil {
		return err
	}
	// Open the database we created.
	err = destination.Open(metabase.ReplaceExistingOrCreateNew)
	if err != nil {
		return errors.New("could not open archive")
	}
	defer destination.Close()

	// Attach the destination
	// SONAR go:S2077: We cannot use a prepared statement. The DuckDB parser does not support
	// using prepared statements for ATTACH statements; it must be a string literal.
	// https://duckdb.org/docs/2.0/sql/query_syntax/prepared_statements
	// The substitution here is safe because we compute this filename.
	attachDestinationQ := fmt.Sprintf(`ATTACH '%s' AS destination`, destination.FullFilename()) // NOSONAR
	_, err = inMem.Exec(attachDestinationQ)                                                     // NOSONAR
	if err != nil {
		return err
	}

	zap.L().Info("consolidating",
		zap.String("source_glob", cp.Glob()),
		zap.String("destination_type", fmt.Sprintf("%T", cp)))

	var allTables = []struct {
		table   string
		columns string
		insert  string
	}{
		{"event", "inserted, key_id, cluster, tags, data",
			`INSERT INTO destination.{{table}} ({{columns}}) 
			 SELECT {{columns}} FROM read_duckdb('{{glob}}', table_name='{{table}}')`},
		{"summary", "inserted, key_id, date, operation, tags, data",
			`INSERT INTO destination.{{table}} ({{columns}}) 
			 SELECT {{columns}} FROM read_duckdb('{{glob}}', table_name='{{table}}')`},
	}
	// Normally, string interpolation in a query is *very, very bad*.
	// Here, these are values that we control. The user does not. Hence, we'll
	// build the query to copy from the globbed database into the destination.
	// SONAR go:S2077
	// Further, we flag NOSONAR below because we cannot build a dynamic query with
	// placeholders for (say) the database we are INSERTing into. Likewise, we cannot
	// replace the `read_duckdb` glob with a parameter. We are using safe, computed values for
	// this dynamicism.
	for _, tt := range allTables {
		replacer := strings.NewReplacer(
			"{{table}}", tt.table,
			"{{columns}}", tt.columns,
			"{{glob}}", cp.Glob(),
		)

		copyQ := replacer.Replace(tt.insert)
		zap.L().Info("consolidation_query", zap.String("q", copyQ))

		// Copy the table.
		_, err = inMem.Exec(copyQ) // NOSONAR
		if err != nil {
			return err
		}
	}
	return nil
}

func countFiles(glob string) int {
	matches, err := filepath.Glob(glob)
	if err != nil {
		return 0
	}
	return len(matches)
}
