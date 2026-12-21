package csp

import (
	"context"
	"errors"
	"runtime"
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
	_ "github.com/duckdb/duckdb-go/v2" // DuckDB SQL driver
	"go.uber.org/zap"
)

// For use in infinite contexts
func FlushBuffers(ctx context.Context, chFlushIn <-chan types.EventBuffer) {
	for {
		err := FlushBuffersOnce(ctx, chFlushIn)
		if err != nil {
			return
		}
		runtime.GC()
	}
}

func FlushBuffersOnce(ctx context.Context, chFlushIn <-chan types.EventBuffer) error {
	var eventBuffer types.EventBuffer

	// Handle context via cancelation
	select {
	case <-ctx.Done():
		zap.L().Info("exiting FlushBuffersOnce via context cancellation")
		return errors.New("exiting via context")
	case eventBuffer = <-chFlushIn:
		// Do nothing
	}

	// org := organizeEvents(eventBuffer)
	org := make(map[string][]*types.Event, 0)
	// Organize the events
	if eventBuffer.EventBufferLength <= 0 {
		zap.L().Info("no events in buffer")
		return nil
	}

	for _, evt := range eventBuffer.Events {
		if evt != nil {
			if _, exists := org[evt.AppId]; !exists {
				org[evt.AppId] = make([]*types.Event, 0)
			}
			org[evt.AppId] = append(org[evt.AppId], evt)
		}
	}
	// Flush them
	for _, events := range org {
		start := time.Now() // Record the start time
		inserted, err := ManyEvents(events)
		end := time.Now()
		if err != nil {
			zap.L().Info("failed to flush many events",
				zap.Int64("inserted", inserted),
				zap.Error(err))
		}
		zap.L().Info("appended events",
			zap.Int64("count", inserted),
			zap.Int64("milliseconds", time.Duration(end.Sub(start)).Milliseconds()))
	}

	return nil
}
