package csp

import (
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/embedfs"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"go.uber.org/zap"
)

const GO_DATE_FORMAT string = "2006-01-02"

func getDb(app types.App, ymd string) (*metabase.Metabase, error) {
	id, err := metabase.NewInstanceDatabase(&metabase.InstanceParams{
		App:      app,
		YYYYMMDD: ymd,
	})
	if err != nil {
		zap.L().Error("could not create instance database")
		return nil, err
	}
	err = id.Open(metabase.OpenExistingOrCreateNew)
	if err != nil {
		zap.L().Error("could not open instance database")
		return nil, err
	}
	return id, nil
}

func firstDateAppearance(app types.App, e *types.Event, id *metabase.Metabase) (*metabase.Metabase, error) {
	if id == nil {
		// Don't assign to `id` until we know there was no error.
		db, err := getDb(app, e.Timestamp.Format(GO_DATE_FORMAT))
		if err != nil {
			return nil, err
		}
		id = db
		id.Lock("ManyEvents")
	}
	return id, nil
}

func differentDateAppearance(app types.App, e *types.Event, id *metabase.Metabase) (*metabase.Metabase, time.Time, error) {
	if id != nil {
		id.Unlock("ManyEvents")
		id.Flush()
		id.Close()
	}
	currentTimestamp := e.Timestamp
	// Don't assign to `id` until we know there was no error.
	db, err := getDb(app, e.Timestamp.Format(GO_DATE_FORMAT))
	if err != nil {
		return nil, time.Now(), err
	}
	id = db
	id.Lock("ManyEvents")

	return id, currentTimestamp, nil
}

func ManyEvents(events []*types.Event) (int64, error) {
	counter := int64(0)
	var app types.App
	var id *metabase.Metabase
	var currentTimestamp time.Time

	if len(events) > 0 {
		app = types.App{
			AppId: events[0].AppId,
			KeyId: events[0].KeyId,
		}
	} else {
		return 0, nil
	}

	for _, e := range events {
		if e != nil {
			// Must be a standard log event
			if e.Timestamp.IsZero() {
				e.Timestamp = time.Now()
				currentTimestamp = e.Timestamp
			}

			// But, it might be an event that had a date set.
			// Is it the same as the last event we saw? If so, do nothing.
			if e.Timestamp.Format(GO_DATE_FORMAT) == currentTimestamp.Format(GO_DATE_FORMAT) {
				// This might be the first time we've seen this date, though.
				db, err := firstDateAppearance(app, e, id)
				if err != nil {
					return -1, err
				}
				id = db
			} else {
				// We found an event with a different date.
				// Close the currently open DB, open a new one for that date.
				db, ts, err := differentDateAppearance(app, e, id)
				if err != nil {
					return -1, err
				}
				id = db
				currentTimestamp = ts
			}

			_, err := metabase.ExecNoLock(id,
				embedfs.EmbeddedEndpoints.GetOrPanic("log_event"),
				[]embedfs.EmbeddedParam{
					{Name: "inserted", Value: e.Timestamp, Type: embedfs.EmbeddedTime},
					{Name: "key_id", Value: e.KeyId, Type: embedfs.EmbeddedString},
					{Name: "cluster", Value: e.Cluster, Type: embedfs.EmbeddedString},
					{Name: "tags", Value: e.Tags, Type: embedfs.EmbeddedJson},
					{Name: "data", Value: e.Data, Type: embedfs.EmbeddedJson},
				})
			if err != nil {
				zap.L().Error("error storing event", zap.Error(err))
				id.Unlock("ManyEvents")
				id.Flush()
				id.Close()
				return -1, err
			}
			counter += 1
		}
	}
	id.Unlock("ManyEvents")
	id.Flush()
	id.Close()
	zap.L().Debug("ManyEvents", zap.Int64("counter", counter))
	return counter, nil
}
