package i18n

import (
	"embed"
	"encoding/json"
	"sync"

	"github.com/jeandeaual/go-locale"
	"github.com/nicksnyder/go-i18n/v2/i18n"
	"golang.org/x/text/language"
)

//go:embed locales/*.json
var localeFS embed.FS

// TagSystem 表示界面语言跟随操作系统。
const TagSystem = "system"

var (
	mu           sync.RWMutex
	bundle       *i18n.Bundle
	localizer    *i18n.Localizer
	current      string
	followSystem bool
)

// Language 可选界面语言（不含「跟随系统」，系统项由 Labels 动态插入）
type Language struct {
	Tag   string
	Label string
}

var Languages = []Language{
	{Tag: "en", Label: "English"},
	{Tag: "zh-Hans", Label: "简体中文"},
	{Tag: "zh-Hant", Label: "繁體中文"},
	{Tag: "es", Label: "Español"},
	{Tag: "ja", Label: "日本語"},
}

func Init() error {
	bundle = i18n.NewBundle(language.English)
	bundle.RegisterUnmarshalFunc("json", json.Unmarshal)

	entries, err := localeFS.ReadDir("locales")
	if err != nil {
		return err
	}
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		data, err := localeFS.ReadFile("locales/" + e.Name())
		if err != nil {
			return err
		}
		if _, err := bundle.ParseMessageFileBytes(data, e.Name()); err != nil {
			return err
		}
	}
	UseSystemLocale()
	return nil
}

func Locale() string {
	mu.RLock()
	defer mu.RUnlock()
	return current
}

// FollowSystem 当前是否跟随系统语言。
func FollowSystem() bool {
	mu.RLock()
	defer mu.RUnlock()
	return followSystem
}

// PreferenceTag 返回应写入配置的语言偏好：system 或具体 tag。
func PreferenceTag() string {
	mu.RLock()
	defer mu.RUnlock()
	if followSystem {
		return TagSystem
	}
	return current
}

// ApplyPreference 按配置应用语言；空或 system 表示跟随系统。
func ApplyPreference(pref string) {
	if pref == "" || pref == TagSystem {
		UseSystemLocale()
		return
	}
	SetLocale(pref)
}

func SetLocale(tag string) {
	if tag == "" || tag == TagSystem {
		UseSystemLocale()
		return
	}
	mu.Lock()
	defer mu.Unlock()
	followSystem = false
	current = tag
	localizer = i18n.NewLocalizer(bundle, tag, "en")
}

func UseSystemLocale() {
	tag := "en"
	if loc, err := locale.GetLocale(); err == nil && loc != "" {
		tag = matchLocale(loc)
	}
	mu.Lock()
	defer mu.Unlock()
	followSystem = true
	current = tag
	localizer = i18n.NewLocalizer(bundle, tag, "en")
}

func matchLocale(loc string) string {
	tags := make([]language.Tag, len(Languages))
	for i, l := range Languages {
		tags[i] = language.MustParse(l.Tag)
	}
	user, err := language.Parse(loc)
	if err != nil {
		return "en"
	}
	matcher := language.NewMatcher(tags)
	best, _, _ := matcher.Match(user)
	base, _ := best.Base()
	// 繁体：zh-TW / zh-HK → zh-Hant
	if base.String() == "zh" {
		if r, _ := user.Region(); r.String() == "TW" || r.String() == "HK" || r.String() == "MO" {
			return "zh-Hant"
		}
		if s, _ := user.Script(); s.String() == "Hant" {
			return "zh-Hant"
		}
		return "zh-Hans"
	}
	return best.String()
}

func LabelForTag(tag string) string {
	if tag == TagSystem {
		return T("lang.system")
	}
	for _, l := range Languages {
		if l.Tag == tag {
			return l.Label
		}
	}
	return Languages[0].Label
}

// SelectedLabel 语言下拉当前应显示的文案。
func SelectedLabel() string {
	if FollowSystem() {
		return T("lang.system")
	}
	return LabelForTag(Locale())
}

func TagForLabel(label string) string {
	if label == T("lang.system") {
		return TagSystem
	}
	for _, l := range Languages {
		if l.Label == label {
			return l.Tag
		}
	}
	return "en"
}

func Labels() []string {
	out := make([]string, 0, len(Languages)+1)
	out = append(out, T("lang.system"))
	for _, l := range Languages {
		out = append(out, l.Label)
	}
	return out
}

// T 翻译消息；data 为模板变量 map
func T(key string, data ...map[string]any) string {
	mu.RLock()
	loc := localizer
	mu.RUnlock()
	if loc == nil {
		return key
	}
	var td any
	if len(data) > 0 {
		td = data[0]
	}
	msg, err := loc.Localize(&i18n.LocalizeConfig{
		MessageID:    key,
		TemplateData: td,
	})
	if err != nil {
		return key
	}
	return msg
}
