package csp

import (
	"context"
	"testing"
	"time"

	"github.com/CMSgov/cdap/terraform/services/121-its-log/app/src/api/internal/types"
)

func TestContext(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	bufferLength := 3
	bufferFlushWaitSec := 3

	// Build the process network for buffering and
	// saving events that come in via the API
	chEb := make(chan types.EventBuffer)
	chEvt := make(chan *types.Event)

	go Enqueue(ctx, chEvt, chEb, bufferLength, bufferFlushWaitSec)
	cancel()
}

func TestEnqueueTimesOut(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	bufferLength := 3
	bufferFlushWaitSec := 3

	// Build the process network for buffering and
	// saving events that come in via the API
	chEb := make(chan types.EventBuffer)
	chEvt := make(chan *types.Event)

	go Enqueue(ctx, chEvt, chEb, bufferLength, bufferFlushWaitSec)

	// Start the clock
	start := time.Now()
	go func() {
		// Enqueue one event
		chEvt <- &types.Event{}
	}()
	// Block on reading the channel
	<-chEb
	// Measure the elapsed t ime
	delta := time.Since(start)
	// Did we wait long enough?
	if delta < time.Duration(bufferFlushWaitSec) {
		t.Error("buffer flushed too fast")
	}
	// Shut down the Enqueue function
	cancel()
}

func TestEnqueueImmediateFlush(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	bufferLength := 3
	bufferFlushWaitSec := 5
	done := make(chan bool)

	go func() {
		// Build the process network for buffering and
		// saving events that come in via the API
		chEb := make(chan types.EventBuffer)
		chEvt := make(chan *types.Event)

		go Enqueue(ctx, chEvt, chEb, bufferLength, bufferFlushWaitSec)

		// Start the clock
		start := time.Now()

		go func() {
			// Enqueue more events than the buffer size
			// Do this async, so the block on the next line can wait.
			for range bufferLength * 2 {
				chEvt <- &types.Event{}
			}
		}()
		// Block on reading the channel
		<-chEb
		// Measure the elapsed time
		delta := time.Since(start)
		// Did we wait long enough?
		if time.Duration(delta.Seconds()) > time.Duration(bufferFlushWaitSec) {
			t.Errorf("buffer did not flush as soon as full")
		}

		// Shut down the Enqueue function
		cancel()
		done <- true
	}()

	select {
	case <-time.After(time.Duration(bufferLength) * time.Second):
		t.Fatalf("Test timed out after %d seconds", bufferLength)
	case <-done:
		// Test finished successfully
	}
}
