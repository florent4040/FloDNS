package main

// Radar : nombre de demandes par entreprise, pays et heure. Aucun nom de site n'est retenu.
// Enquête : noms demandés pendant un enregistrement lancé à la main, en mémoire seulement.
// Rien ici n'utilise de minuterie ni le réseau : tout se fait au passage d'une requête.

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

// Une ligne par entreprise : nom, pays du siège, domaines. Le domaine le plus précis l'emporte.
const floCompanyTable = `Apple|US|apple.com icloud.com icloud-content.com mzstatic.com cdn-apple.com apple-dns.net apple-cloudkit.com aaplimg.com apple.news itunes.com me.com apple-mapkit.com push-apple.com.akadns.net
Google|US|google.com google.fr googleapis.com gstatic.com googleusercontent.com ggpht.com gvt1.com gvt2.com gvt3.com goo.gl withgoogle.com chrome.com android.com recaptcha.net google.dev firebaseio.com firebaseapp.com app-measurement.com crashlytics.com
Google Publicité|US|doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagmanager.com googletagservices.com adservice.google.com admob.com 2mdn.net app-analytics-services.com
YouTube|US|youtube.com youtu.be ytimg.com googlevideo.com youtube-nocookie.com youtubei.googleapis.com youtube.googleapis.com
Meta|US|facebook.com facebook.net fbcdn.net fb.com fb.me fbsbx.com messenger.com meta.com oculus.com threads.net threads.com
Instagram|US|instagram.com cdninstagram.com ig.me
WhatsApp|US|whatsapp.com whatsapp.net wa.me
Amazon|US|amazon.com amazon.fr amazon.de amazon.co.uk media-amazon.com ssl-images-amazon.com amazon-adsystem.com a2z.com amazonvideo.com primevideo.com aiv-cdn.net alexa.com
Amazon Web Services|US|amazonaws.com cloudfront.net awsglobalaccelerator.com aws.dev awsstatic.com amazoncognito.com
Microsoft|US|microsoft.com microsoftonline.com windows.net windows.com azure.com azureedge.net azurewebsites.net azurefd.net trafficmanager.net office.com office365.com office.net outlook.com live.com bing.com msn.com skype.com sharepoint.com visualstudio.com xbox.com xboxlive.com clarity.ms msftconnecttest.com s-microsoft.com
GitHub|US|github.com githubusercontent.com githubassets.com github.io ghcr.io
LinkedIn|US|linkedin.com licdn.com
Cloudflare|US|cloudflare.com cloudflare.net cloudflareinsights.com cloudflare-dns.com workers.dev pages.dev one.one.one.one cloudflarestorage.com
Akamai|US|akamai.net akamaiedge.net akamaized.net akamaihd.net akamaitechnologies.com akadns.net edgekey.net edgesuite.net akamai.com
Fastly|US|fastly.net fastlylb.net fastly.com fastly-edge.com
ByteDance (TikTok)|CN|tiktok.com tiktokv.com tiktokv.eu tiktokcdn.com tiktokcdn-eu.com tiktokcdn-us.com byteoversea.com ibyteimg.com ttwstatic.com ibytedtos.com bytedance.com isnssdk.com capcut.com
X (Twitter)|US|x.com twitter.com twimg.com t.co
Snapchat|US|snapchat.com sc-cdn.net snapads.com snapkit.com sc-gw.com sc-static.net
Reddit|US|reddit.com redd.it redditstatic.com redditmedia.com
Discord|US|discord.com discordapp.com discordapp.net discord.gg discord.media
Pinterest|US|pinterest.com pinterest.fr pinimg.com
Telegram|AE|telegram.org t.me telegram.me telesco.pe
Signal|US|signal.org signal.art whispersystems.org
Netflix|US|netflix.com netflix.net nflxvideo.net nflximg.net nflxso.net nflxext.com
Disney|US|disneyplus.com disney-plus.net bamgrid.com dssott.com disney.com go.com
Spotify|SE|spotify.com scdn.co spotifycdn.com spotify.net
Deezer|FR|deezer.com dzcdn.net deezer.net
Twitch|US|twitch.tv ttvnw.net jtvnw.net twitchcdn.net
OpenAI|US|openai.com chatgpt.com oaistatic.com oaiusercontent.com
Anthropic|US|anthropic.com claude.ai claude.com claudeusercontent.com
Mistral AI|FR|mistral.ai
Mozilla|US|mozilla.org mozilla.com mozilla.net firefox.com mozgcp.net
Wikimedia|US|wikipedia.org wikimedia.org wikidata.org
DuckDuckGo|US|duckduckgo.com duck.com
Proton|CH|proton.me protonmail.com protonvpn.com protonmail.ch
Samsung|KR|samsung.com samsungcloud.com samsungcloudsolution.com samsungelectronics.com smartthings.com
Xiaomi|CN|xiaomi.com mi.com miui.com xiaomi.net mi-img.com
Huawei|CN|huawei.com hicloud.com dbankcloud.com
Alibaba|CN|alibaba.com aliexpress.com alicdn.com aliyuncs.com alibabacloud.com taobao.com
Tencent|CN|tencent.com qq.com wechat.com gtimg.com myqcloud.com weixin.qq.com
Temu|CN|temu.com kwcdn.com
Shein|SG|shein.com ltwebstatic.com shein.fr
PayPal|US|paypal.com paypalobjects.com braintreegateway.com
Stripe|US|stripe.com stripe.network
Uber|US|uber.com cdn-uber.com ubereats.com
Airbnb|US|airbnb.com airbnb.fr muscache.com
Booking|NL|booking.com bstatic.com
Vinted|LT|vinted.com vinted.fr vinted.net
Leboncoin|FR|leboncoin.fr leboncoin.io lbcstatic.com
Cdiscount|FR|cdiscount.com cdscdn.com
Orange|FR|orange.fr orange.com wanadoo.fr orangecustomers.net woopic.com sosh.fr
SFR|FR|sfr.fr sfr.net red-by-sfr.fr
Bouygues Telecom|FR|bouyguestelecom.fr bbox.fr
Free|FR|free.fr free-mobile.fr freebox.fr proxad.net
État français|FR|gouv.fr service-public.fr ameli.fr caf.fr francetravail.fr laposte.fr
OVHcloud|FR|ovh.net ovh.com ovhcloud.com
Scaleway|FR|scaleway.com scw.cloud
Hetzner|DE|hetzner.com hetzner.cloud your-server.de
Criteo|FR|criteo.com criteo.net
Teads|FR|teads.tv teads.com
Smart AdServer|FR|smartadserver.com sascdn.com equativ.com
AppsFlyer|IL|appsflyer.com appsflyersdk.com onelink.me appsflyer-cn.com
Adjust|DE|adjust.com adjust.io adjust.world adjust.net.in
Branch|US|branch.io app.link bnc.lt
AppLovin|US|applovin.com applvn.com
Unity Ads|US|unityads.unity3d.com unity3d.com unity.com supersonicads.com ironsrc.com is.com
Vungle|US|vungle.com liftoff.io
InMobi|IN|inmobi.com inmobicdn.net
Mintegral|CN|mintegral.com mintegral.net rayjump.com mtgglobals.com
Outbrain et Taboola|US|outbrain.com outbrainimg.com taboola.com taboolasyndication.com
The Trade Desk|US|adsrvr.org
Magnite|US|rubiconproject.com magnite.com
PubMatic|US|pubmatic.com
Xandr|US|adnxs.com adnxs-simple.com
Adobe|US|adobe.com adobe.io demdex.net omtrdc.net typekit.net adobedtm.com 2o7.net everesttech.net
Salesforce|US|salesforce.com force.com exacttarget.com krxd.net evergage.com
Oracle|US|oracle.com bluekai.com oraclecloud.com addthis.com
comScore|US|comscore.com scorecardresearch.com
Sentry|US|sentry.io sentry-cdn.com
Segment|US|segment.io segment.com
Amplitude|US|amplitude.com
Mixpanel|US|mixpanel.com mxpnl.com
Braze|US|braze.com braze.eu appboy.com
OneSignal|US|onesignal.com
Batch|FR|batch.com
Didomi|FR|didomi.io privacy-center.org
OneTrust|US|onetrust.com cookielaw.org cookiepro.com
New Relic|US|newrelic.com nr-data.net
Datadog|US|datadoghq.com datadoghq.eu datadoghq-browser-agent.com
Bugsnag|US|bugsnag.com
Yandex|RU|yandex.ru yandex.com yandex.net appmetrica.yandex.net ya.ru yastatic.net
VK|RU|vk.com vk.ru userapi.com mail.ru
Roblox|US|roblox.com rbxcdn.com
Epic Games|US|epicgames.com epicgames.dev unrealengine.com
Steam (Valve)|US|steampowered.com steamcommunity.com steamstatic.com steamcontent.com
Sony PlayStation|JP|playstation.com playstation.net sonyentertainmentnetwork.com
Nintendo|JP|nintendo.net nintendo.com nintendo-europe.com
Digitale Gesellschaft|CH|digitale-gesellschaft.ch
SWITCH|CH|switch.ch
Applied Privacy|AT|applied-privacy.net
Quad9|CH|quad9.net`

type floCompany struct {
	name, home string
}

var floCompanies = sync.OnceValue(func() map[string]*floCompany {
	out := map[string]*floCompany{}
	for line := range strings.Lines(floCompanyTable) {
		parts := strings.SplitN(strings.TrimSpace(line), "|", 3)
		company := &floCompany{parts[0], parts[1]}
		for domain := range strings.FieldsSeq(parts[2]) {
			out[domain] = company
		}
	}
	return out
})

// floCompanyOf rend l'entreprise d'un nom, ou nil si elle n'est pas dans la table.
func floCompanyOf(name string) *floCompany {
	table := floCompanies()
	for {
		if c := table[name]; c != nil {
			return c
		}
		_, rest, ok := strings.Cut(name, ".")
		if !ok {
			return nil
		}
		name = rest
	}
}

// --- Pays d'une adresse. Le fichier (voir build.yml) est lu en place, sans occuper la mémoire du tunnel.

type floLands struct {
	codes, v4, v6 []byte
}

const floLandMagic = "FLO1"

func floOpenLands(path string) *floLands {
	file, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || info.Size() < 16 {
		return nil
	}
	raw, err := syscall.Mmap(int(file.Fd()), 0, int(info.Size()), syscall.PROT_READ, syscall.MAP_PRIVATE)
	if err != nil {
		return nil
	}
	count := func(at int) int { return int(binary.BigEndian.Uint32(raw[at:])) }
	codes, v4, v6 := count(4)*2, count(8)*5, count(12)*9
	if string(raw[:4]) != floLandMagic || 16+codes+v4+v6 != len(raw) {
		_ = syscall.Munmap(raw)
		return nil
	}
	return &floLands{raw[16 : 16+codes], raw[16+codes : 16+codes+v4], raw[16+codes+v4:]}
}

// floLandTable n'est ouverte qu'une fois : un changement de réglage redémarre le moteur, pas l'extension.
var (
	floLandMu    sync.Mutex
	floLandTable = map[string]*floLands{}
)

func floLandsAt(path string) *floLands {
	if path == "" {
		return nil
	}
	floLandMu.Lock()
	defer floLandMu.Unlock()
	if l, ok := floLandTable[path]; ok {
		return l
	}
	l := floOpenLands(path)
	floLandTable[path] = l
	return l
}

// of rend le code du pays où se trouve le serveur, "" s'il est inconnu.
func (l *floLands) of(a netip.Addr) string {
	if l == nil || !a.IsValid() {
		return ""
	}
	a = a.Unmap()
	raw := a.As16()
	key, table, size := raw[:8], l.v6, 9
	if a.Is4() {
		key, table, size = raw[12:], l.v4, 5
	}
	low, high := 0, len(table)/size
	for low < high { // dernière plage qui commence avant l'adresse
		middle := (low + high) / 2
		if bytes.Compare(table[middle*size:middle*size+size-1], key) <= 0 {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low == 0 {
		return ""
	}
	code := int(table[low*size-1]) * 2
	if code == 0 || code+2 > len(l.codes) {
		return ""
	}
	return string(l.codes[code : code+2])
}

// --- Radar

const floRadarDays = 7

type floPlace struct {
	Company string `json:"c"` // "" : absente de la table
	Land    string `json:"l"`
}

type floTally struct {
	floPlace
	Count   int64 `json:"n"`
	Blocked int64 `json:"b"`
}

type floHour struct {
	T    int64       `json:"t"`
	Rows []*floTally `json:"r"`
}

type floRadar struct {
	mu      sync.Mutex
	path    string
	hours   []*floHour
	dirty   bool
	savedAt time.Time
}

func floLoadRadar(dir string) *floRadar {
	r := &floRadar{path: filepath.Join(dir, "radar.json"), savedAt: time.Now()}
	if raw, err := os.ReadFile(r.path); err == nil {
		_ = json.Unmarshal(raw, &r.hours)
	}
	r.hours = slices.DeleteFunc(r.hours, func(h *floHour) bool { return h == nil })
	return r
}

func (r *floRadar) count(place floPlace, blocked bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now()
	hour := now.Unix() / 3600 * 3600
	if n := len(r.hours); n == 0 || r.hours[n-1].T != hour {
		oldest := now.AddDate(0, 0, -floRadarDays).Unix()
		r.hours = slices.DeleteFunc(r.hours, func(h *floHour) bool { return h.T < oldest })
		r.hours = append(r.hours, &floHour{T: hour})
	}
	r.dirty = true
	h := r.hours[len(r.hours)-1]
	i := slices.IndexFunc(h.Rows, func(t *floTally) bool { return t.floPlace == place })
	if i < 0 {
		i = len(h.Rows)
		h.Rows = append(h.Rows, &floTally{floPlace: place})
	}
	h.Rows[i].Count++
	if blocked {
		h.Rows[i].Blocked++
	}
}

func (r *floRadar) save(force bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.dirty || !force && time.Since(r.savedAt) < floStatsSave {
		return
	}
	r.dirty, r.savedAt = false, time.Now()
	if raw, err := json.Marshal(r.hours); err == nil {
		_ = os.WriteFile(r.path, raw, 0o600)
	}
}

func (r *floRadar) clear() {
	r.mu.Lock()
	r.hours, r.dirty = nil, false
	r.mu.Unlock()
	_ = os.Remove(r.path)
}

func (r *floRadar) report() []byte {
	r.mu.Lock()
	defer r.mu.Unlock()
	homes := map[string]string{}
	for _, c := range floCompanies() {
		homes[c.name] = c.home
	}
	raw, err := json.Marshal(map[string]any{"hours": append([]*floHour{}, r.hours...), "homes": homes})
	if err != nil {
		return []byte(`{"error":"json"}`)
	}
	return raw
}

// --- Enquête

const (
	floProbeMax  = 10 * time.Minute // fin d'elle-même, si on oublie de l'arrêter
	floProbeCalm = 10 * time.Second // ce qui est demandé avant d'ouvrir l'appli est du bruit de fond
	floProbeKeep = 600
)

type floSeen struct {
	Name    string `json:"name"`
	Count   int    `json:"count"`
	First   int64  `json:"first"`
	Blocked bool   `json:"blocked"`
	Calm    bool   `json:"calm"`
	Company string `json:"company"`
	Home    string `json:"home"`
	Land    string `json:"land"`
}

// Hors du moteur : bloquer un domaine le redémarre, et l'enregistrement doit survivre.
type floCapture struct {
	on      atomic.Bool
	mu      sync.Mutex
	started time.Time
	seen    map[string]*floSeen
}

var floProbeNow floCapture

func (c *floCapture) start() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.started, c.seen = time.Now(), map[string]*floSeen{}
	c.on.Store(true)
}

func (c *floCapture) note(name string, addrs []netip.Addr, lands *floLands, blocked bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	age := time.Since(c.started)
	if !c.on.Load() || age > floProbeMax {
		c.on.Store(false)
		return
	}
	s := c.seen[name]
	if s == nil {
		if len(c.seen) >= floProbeKeep {
			return
		}
		s = &floSeen{Name: name, First: time.Now().Unix(), Calm: age < floProbeCalm}
		if company := floCompanyOf(name); company != nil {
			s.Company, s.Home = company.name, company.home
		}
		c.seen[name] = s
	}
	s.Count++
	s.Blocked = s.Blocked || blocked
	for _, a := range addrs {
		if s.Land != "" {
			break
		}
		s.Land = lands.of(a)
	}
}

// report rend ce qui a été vu. stop arrête et oublie tout : la suite n'appartient qu'à l'appli.
func (c *floCapture) report(stop bool) map[string]any {
	c.mu.Lock()
	defer c.mu.Unlock()
	if time.Since(c.started) > floProbeMax {
		c.on.Store(false)
	}
	seen := []floSeen{}
	for _, s := range c.seen {
		seen = append(seen, *s)
	}
	slices.SortFunc(seen, func(a, b floSeen) int {
		if a.First != b.First {
			return int(a.First - b.First)
		}
		return strings.Compare(a.Name, b.Name)
	})
	if stop {
		c.on.Store(false)
		c.seen = nil
	}
	return map[string]any{"on": c.on.Load(), "started": c.started.Unix(), "seen": seen}
}

// spot reçoit chaque nom demandé, avec les adresses de la réponse quand il y en a une.
func (e *floEngine) spot(name string, addrs []netip.Addr, blocked bool) {
	if !strings.Contains(name, ".") || strings.HasSuffix(name, ".arpa") {
		return
	}
	if floProbeNow.on.Load() {
		floProbeNow.note(name, addrs, e.lands, blocked)
	}
	if e.radar == nil {
		return
	}
	place := floPlace{}
	if company := floCompanyOf(name); company != nil {
		place.Company = company.name
	}
	if !blocked && len(addrs) > 0 {
		place.Land = e.lands.of(addrs[0])
	}
	e.radar.count(place, blocked)
}
