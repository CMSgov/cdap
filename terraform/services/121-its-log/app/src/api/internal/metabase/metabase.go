package metabase

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path"
	"strings"
	"sync"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/constants"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/embedfs"
	_ "github.com/duckdb/duckdb-go/v2" // DuckDB SQL driver
	"github.com/spf13/viper"
	"go.uber.org/zap"
)

type Metabase struct {
	config                 MetaParams
	ConsolidationTimeframe MetaType
	lock                   sync.Mutex
	path                   string
	filename               string
	// Context                context.Context
	db       *sql.DB
	location FilesystemLocation
	openMode MetabaseOpenMode
}

const DUCKDB_EXTENSION = "duckdb"

///////////////////////////////////////////////////////////////////////////
///////////////////////////////////////////////////////////////////////////
// METABASE
///////////////////////////////////////////////////////////////////////////
///////////////////////////////////////////////////////////////////////////

func getPath(kind MetaType) string {
	p := "BAD_PATH"
	switch kind {
	case Instance:
		p = viper.GetString(constants.VIPER_STORAGE_PATH)
	case Daily:
		p = viper.GetString(constants.VIPER_ARCHIVE_PATH)
	case Monthly:
		p = viper.GetString(constants.VIPER_ARCHIVE_PATH)
	case Yearly:
		p = viper.GetString(constants.VIPER_ARCHIVE_PATH)
	case Full:
		p = viper.GetString(constants.VIPER_ARCHIVE_PATH)
	default:
		panic("cannot get path for invalid MetaType")
	}
	return p
}
func NewMetabase(kind MetaType, filename string) (*Metabase, error) {

	return &Metabase{
		ConsolidationTimeframe: kind,
		db:                     nil,
		path:                   getPath(kind),
		filename:               filename,
	}, nil
}

func NewInstanceDatabase(config MetaParams) (*Metabase, error) {
	config.(*InstanceParams).instanceId = viper.GetString(constants.VIPER_INSTANCE_ID)
	return &Metabase{
		ConsolidationTimeframe: Instance,
		db:                     nil,
		path:                   getPath(Instance),
		config:                 config,
	}, nil
}

func NewDailyDatabase(config MetaParams) (*Metabase, error) {
	return &Metabase{
		ConsolidationTimeframe: Daily,
		db:                     nil,
		path:                   getPath(Daily),
		config:                 config,
	}, nil
}

func NewMonthlyDatabase(config MetaParams) (*Metabase, error) {
	return &Metabase{
		ConsolidationTimeframe: Monthly,
		db:                     nil,
		path:                   getPath(Monthly),
		config:                 config,
	}, nil
}

func NewYearlyDatabase(config MetaParams) (*Metabase, error) {
	return &Metabase{
		ConsolidationTimeframe: Yearly,
		db:                     nil,
		path:                   getPath(Yearly),
		config:                 config,
	}, nil
}

func NewFullDatabase(config MetaParams) (*Metabase, error) {
	return &Metabase{
		ConsolidationTimeframe: Full,
		db:                     nil,
		path:                   getPath(Full),
		config:                 config,
	}, nil
}

func (M *Metabase) GetDB() *sql.DB {
	return M.db
}

func (M *Metabase) MakeDestinationFilename(export bool, extension string, suffix string) string {
	segments := []string{}

	segments = append(segments, M.config.GetApp().AppId)

	switch M.ConsolidationTimeframe {
	case Instance:
		segments = append(segments, "instance")
		segments = append(segments, M.config.(*InstanceParams).instanceId)
		segments = append(segments, M.config.(*InstanceParams).YYYYMMDD)
	case Daily:
		segments = append(segments, "daily")
		segments = append(segments, M.config.(*DailyParams).YYYYMMDD)
	case Monthly:
		segments = append(segments, "monthly")
		segments = append(segments, fmt.Sprintf("%d-%02d",
			M.config.(*MonthlyParams).YearNumber,
			M.config.(*MonthlyParams).MonthNumber,
		))
	case Yearly:
		segments = append(segments, "yearly")
		segments = append(segments, fmt.Sprintf("%d",
			M.config.(*YearlyParams).YearNumber,
		))
	case Full:
		segments = append(segments, "full")
	default:
		panic("cannot get filename of unknown MetabaseConsolidationTimeframe")
	}

	if suffix != "" {
		segments = append(segments, suffix)
	}

	filename := strings.Join(segments, "_") + "." + extension

	p := M.path
	if export {
		p = viper.GetString(constants.VIPER_EXPORT_PATH)
	}

	return path.Join(p, filename)
}

func (M *Metabase) FullFilename() string {
	return M.MakeDestinationFilename(false, DUCKDB_EXTENSION, "")
}

func (M *Metabase) CheckExists() bool {
	full := M.FullFilename()
	_, err := os.Stat(full)
	// If we don't get an error, the file exists.
	if err == nil {
		return true
	} else if errors.Is(err, os.ErrNotExist) {
		return false
	} else {
		// Other errors could have occurred; for example,
		// there could be a disk error. Instead of handling everything,
		// we'll log the error, and indicate we cannot find the file.
		zap.L().Info("unknown error; file effectively does not exist",
			zap.Error(err))
		return false
	}
}

func (M *Metabase) Lock(loc string) {
	zap.L().Debug("== LOCK ==",
		zap.String("location", loc),
		zap.String("db", M.FullFilename()))
	M.lock.Lock()
}

func (M *Metabase) Unlock(loc string) {
	zap.L().Debug("== UNLOCK ==",
		zap.String("location", loc),
		zap.String("db", M.FullFilename()))
	M.lock.Unlock()
}

type openHandlerMap map[MetabaseOpenMode]func(M *Metabase) (bool, error)

var openHandlers openHandlerMap = openHandlerMap{
	OpenExistingOnly: func(M *Metabase) (bool, error) {
		if M.CheckExists() {
			zap.L().Info("OpenExistingOnly")
		} else {
			return false, errors.New("database does not exist")
		}
		return false, nil
	},
	OpenExistingOrCreateNew: func(M *Metabase) (bool, error) {
		if M.CheckExists() {
			zap.L().Info("OpenExisting")
			return false, nil
		} else {
			zap.L().Info("CreateNew")
			return true, nil
		}
	},
	ReplaceExisting: func(M *Metabase) (bool, error) {
		if M.CheckExists() {
			zap.L().Info("ReplaceIfExists")
			// delete if it exists, and then fall through.
			delErr := M.Delete()
			if delErr != nil {
				return false, delErr
			}
			return true, nil
		} else {
			return false, errors.New("cannot replace on open; database does not exist: " + M.FullFilename())
		}
	},
	CreateNew: func(M *Metabase) (bool, error) {
		if M.CheckExists() {
			zap.L().Info("CreateNew")
			return false, errors.New("cannot open; already exists")
		}
		return true, nil
	},
	ReplaceExistingOrCreateNew: func(M *Metabase) (bool, error) {
		if M.CheckExists() {
			zap.L().Info("ReplaceExistingOrCreateNew")
			// delete if it exists, and then fall through.
			delErr := M.Delete()
			if delErr != nil {
				return false, delErr
			}
		}
		if M.CheckExists() {
			zap.L().Fatal("database should not exist at this point")
		}
		return true, nil
	},
}

func (M *Metabase) Open(mode MetabaseOpenMode) error {
	// Handle the mode, and decide if we have to touch a file.
	touch, err := openHandlers[mode](M)
	if err != nil {
		return err
	}

	if touch {
		db, err := sql.Open("duckdb", M.FullFilename())
		if err != nil {
			return errors.New("open: " + err.Error())
		}
		db.SetMaxIdleConns(0)
		M.db = db
		if db == nil {
			return errors.New("database is nil")
		}
		db.Close()
	}

	db, err := sql.Open("duckdb", M.FullFilename())
	if err != nil {
		return errors.New("open: " + err.Error())
	}
	db.SetMaxIdleConns(0)
	if db == nil {
		return errors.New("database is nil")
	}
	M.db = db
	// Create the tables.
	_, err = Exec(M, embedfs.EmbeddedSchema.Files["schema"], []embedfs.EmbeddedParam{})
	if err != nil {
		return err
	}

	if !M.CheckExists() {
		return errors.New("file does not exist after open")
	}

	return err
}

func (M *Metabase) Close() error {
	if M.GetDB() != nil {
		err := M.GetDB().Close()
		if err != nil {
			return err
		}
		zap.L().Info("database closed via Close()")
	} else {
		zap.L().Debug("not closing, DB was nil")
	}
	return nil
}

func (M *Metabase) Flush() error {
	if M.GetDB() != nil {
		// This flushes any outstanding actions/transactions on the DuckDB.
		// Good to do before closing the file or doing any operations on the DB file itself.
		_, err := M.GetDB().Exec("CHECKPOINT;")
		if err != nil {
			return err
		}
	}
	return nil
}

func (M *Metabase) Delete() error {
	M.Close()
	err := os.Remove(M.FullFilename())
	if err != nil {
		zap.L().Error("could not delete",
			zap.String("filename", M.FullFilename()))
		return err
	}

	if M.CheckExists() {
		return errors.New("failed to delete database")
	}

	return nil
}
