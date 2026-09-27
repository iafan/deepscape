package pluginkit

import (
	"encoding/json"
	"net/http"
)

// Option is one choice of an `enum` property: the stored value and the label
// shown for it.
type Option struct {
	Value string `json:"value"`
	Label string `json:"label"`
}

// Property is an app's runtime update to the property of the same Key that
// its manifest declares: each field it sets replaces the declared one. An app
// whose manifest declares `dynamicProperties` answers `GET properties?<args>`
// with a list of them (see ServeProperties), and calls PropertiesChanged when
// that answer goes stale.
type Property struct {
	Key         string   `json:"key"`
	Label       string   `json:"label,omitempty"`
	Placeholder string   `json:"placeholder,omitempty"`
	Options     []Option `json:"options,omitempty"`
	Help        string   `json:"help,omitempty"`
}

// ServeProperties answers a `properties` request with `props`.
func ServeProperties(w http.ResponseWriter, props []Property) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(props)
}
