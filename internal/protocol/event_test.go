package protocol

import "testing"

func TestEventValidateAllowsTitleOnly(t *testing.T) {
	event := Event{Title: "Test"}

	if err := event.Validate(); err != nil {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestEventValidateAllowsBodyOnly(t *testing.T) {
	event := Event{Body: "Test"}

	if err := event.Validate(); err != nil {
		t.Fatalf("Validate() error = %v", err)
	}
}

func TestEventValidateRejectsEmpty(t *testing.T) {
	event := Event{}

	if err := event.Validate(); err != ErrEmptyNotification {
		t.Fatalf("Validate() error = %v, want %v", err, ErrEmptyNotification)
	}
}
