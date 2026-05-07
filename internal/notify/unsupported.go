//go:build !linux

package notify

import (
	"context"
	"errors"
)

type Notification struct {
	App   string
	Title string
	Body  string
}

type Sender struct {
	Command string
}

func NewSender() Sender {
	return Sender{}
}

func (s Sender) Send(ctx context.Context, n Notification) error {
	return errors.New("local desktop notification sender is only implemented on linux")
}
