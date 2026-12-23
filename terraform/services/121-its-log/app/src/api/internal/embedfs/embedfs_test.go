package embedfs

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

func TestEmbedSql(t *testing.T) {
	es := NewEmbedSql("endpoints")
	assert.Equal(t, es.Path, "endpoints")
	es.Init()
	for _, name := range []string{
		"create_etl",
		"create_summary",
		"log_event",
	} {
		assert.True(t, es.Contains(name))
		contents, err := es.Get(name)
		if err != nil {
			t.Error(err)
		}
		assert.Contains(t, contents, "INSERT")
		contents = es.GetOrPanic(name)
		assert.Contains(t, contents, "INSERT")
	}
	_, err := es.Get("nopenopenope")
	if err != nil {
		// Excellent!
	} else {
		t.Error("should not find these contents...")
	}
}
