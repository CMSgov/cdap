package csp

import (
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/embedfs"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/metabase"
	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	"go.uber.org/zap"
)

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

func anyDates(events []*types.Event) bool {
	found := false
	for _, e := range events {
		if !e.Timestamp.IsZero() {
			found = true
		}
	}
	return found
}

func ManyEvents(events []*types.Event) (int64, error) {
	counter := int64(0)
	var app types.App
	if len(events) > 0 {
		app = types.App{
			AppId: events[0].AppId,
			KeyId: events[0].KeyId,
		}
	} else {
		return 0, nil
	}

	var id *metabase.Metabase
	var err error
	var currentTimestamp time.Time

	for _, e := range events {
		if e != nil {
			// Must be a standard log event
			if e.Timestamp.IsZero() {
				e.Timestamp = time.Now()
				currentTimestamp = e.Timestamp
			}

			// But, it might be an event that had a date set.
			// Is it the same as the last event we saw? If so, do nothing.
			if e.Timestamp.Format("2006-01-02") == currentTimestamp.Format("2006-01-02") {
				zap.L().Debug("FOUND SAME DATE", zap.String("date", e.Timestamp.Format("2006-01-02")))
				// This might be the first time we've seen this date, though.
				if id == nil {
					id, err = getDb(app, e.Timestamp.Format("2006-01-02"))
					if err != nil {
						return -1, err
					}
					id.Lock("ManyEvents")
				}
			} else {
				// We found an event with a different date.
				// Close the currently open DB, open a new one for that date.
				if id != nil {
					id.Unlock("ManyEvents")
					id.Flush()
					id.Close()
				}
				currentTimestamp = e.Timestamp
				zap.L().Debug("FOUND NEW DATE", zap.String("date", e.Timestamp.Format("2006-01-02")))
				id, err = getDb(app, e.Timestamp.Format("2006-01-02"))
				if err != nil {
					return -1, err
				}
				id.Lock("ManyEvents")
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
