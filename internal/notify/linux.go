//go:build linux

package notify

import (
	"context"
	"errors"
	"os/exec"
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
	return Sender{Command: "notify-send"}
}

func (s Sender) Send(ctx context.Context, n Notification) error {
	if n.Title == "" && n.Body == "" {
		return errors.New("notification title and body are both empty")
	}

	title := n.Title
	if title == "" {
		title = n.App
	}
	if title == "" {
		title = "Windows VM"
	}

	args := []string{}
	if n.App != "" {
		args = append(args, "--app-name", "Windows VM: "+n.App)
	} else {
		args = append(args, "--app-name", "Windows VM")
	}
	args = append(args, title)
	if n.Body != "" {
		args = append(args, n.Body)
	}

	return exec.CommandContext(ctx, s.Command, args...).Run()
}
