package i18n

import (
	"encoding/json"
	"testing"
)

func TestInitAndTranslate(t *testing.T) {
	if err := Init(); err != nil {
		t.Fatal(err)
	}

	SetLocale("en")
	if got := T("status.waiting"); got != "Waiting for phone" {
		t.Fatalf("en: got %q", got)
	}

	SetLocale("zh-Hans")
	if got := T("status.waiting"); got != "等待手机连接" {
		t.Fatalf("zh-Hans: got %q", got)
	}

	SetLocale("ja")
	if got := T("btn.network"); got != "ネットワーク詳細" {
		t.Fatalf("ja: got %q", got)
	}
}

func TestApplyPreferenceSystem(t *testing.T) {
	if err := Init(); err != nil {
		t.Fatal(err)
	}
	ApplyPreference("")
	if !FollowSystem() {
		t.Fatal("empty preference should follow system")
	}
	ApplyPreference(TagSystem)
	if !FollowSystem() || PreferenceTag() != TagSystem {
		t.Fatalf("system preference: follow=%v pref=%q", FollowSystem(), PreferenceTag())
	}
	SetLocale("zh-Hans")
	if FollowSystem() || PreferenceTag() != "zh-Hans" {
		t.Fatalf("fixed locale: follow=%v pref=%q", FollowSystem(), PreferenceTag())
	}
	if SelectedLabel() != "简体中文" {
		t.Fatalf("selected label = %q", SelectedLabel())
	}
	ApplyPreference(TagSystem)
	if !FollowSystem() {
		t.Fatal("back to system")
	}
	if got := Labels()[0]; got != T("lang.system") {
		t.Fatalf("first label = %q", got)
	}
}

func TestLocaleKeyParity(t *testing.T) {
	if err := Init(); err != nil {
		t.Fatal(err)
	}

	entries, err := localeFS.ReadDir("locales")
	if err != nil {
		t.Fatal(err)
	}

	type msg struct {
		Other string `json:"other"`
	}
	keysByFile := map[string]map[string]msg{}
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		data, err := localeFS.ReadFile("locales/" + name)
		if err != nil {
			t.Fatal(err)
		}
		var messages map[string]msg
		if err := json.Unmarshal(data, &messages); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		for key, m := range messages {
			if m.Other == "" {
				t.Fatalf("%s: key %q has empty translation", name, key)
			}
		}
		keysByFile[name] = messages
	}

	var refFile string
	var refKeys map[string]msg
	for name, keys := range keysByFile {
		if refKeys == nil {
			refFile = name
			refKeys = keys
			continue
		}
		if len(keys) != len(refKeys) {
			t.Fatalf("key count mismatch: %s=%d vs %s=%d", name, len(keys), refFile, len(refKeys))
		}
		for key := range refKeys {
			if _, ok := keys[key]; !ok {
				t.Fatalf("%s missing key %q (present in %s)", name, key, refFile)
			}
		}
		for key := range keys {
			if _, ok := refKeys[key]; !ok {
				t.Fatalf("%s has extra key %q (not in %s)", name, key, refFile)
			}
		}
	}
}
