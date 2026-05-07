package protocol

import "time"

type Event struct {
	ID        string    `json:"id,omitempty"`
	App       string    `json:"app,omitempty"`
	Title     string    `json:"title"`
	Body      string    `json:"body,omitempty"`
	Timestamp time.Time `json:"timestamp,omitempty"`
}

func (e Event) Validate() error {
	if e.Title == "" && e.Body == "" {
		return ErrEmptyNotification
	}
	return nil
}

var ErrEmptyNotification = protocolError("notification title and body are both empty")

type protocolError string

func (e protocolError) Error() string {
	return string(e)
}
