package adb

import (
	"fmt"
	"testing"
)

func TestReversePortsReady(t *testing.T) {
	list := "UsbFfs tcp:52889 tcp:52889\nUsbFfs tcp:52892 tcp:52892"
	if !reversePortsReady(list, 52889, 52892) {
		t.Fatal("expected ready")
	}
	if reversePortsReady(list, 52889, 52893) {
		t.Fatal("data port missing should fail")
	}
	if reversePortsReady("", 52889, 52892) {
		t.Fatal("empty list should fail")
	}
}

func TestReverseAlreadyExistsErr(t *testing.T) {
	if !reverseAlreadyExistsErr(fmt.Errorf("error: listener 'tcp:52889' already exists")) {
		t.Fatal("expected already-exists to be OK")
	}
	if reverseAlreadyExistsErr(fmt.Errorf("device offline")) {
		t.Fatal("offline should not be treated as already-exists")
	}
}
