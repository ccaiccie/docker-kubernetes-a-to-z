package main

import (
	"strings"
	"testing"
)

func TestInfoMentionsUID(t *testing.T) {
	if !strings.Contains(info(), "uid=") {
		t.Fatal("info() should report the uid")
	}
}
