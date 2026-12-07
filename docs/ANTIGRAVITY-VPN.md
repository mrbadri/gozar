# Antigravity CLI و وب‌سرویس‌ها از VPN گذر

هدف: `agy` (CLI آنتی‌گریویتی) و سرویس‌های وب/API آن از همان VPN و kill switch
گذر رد شوند، تا Google به‌جای ایران، خروجی NL را ببیند و خطای
`User location is not supported for the API use` رخ ندهد.

> **قانون نگه‌داری:** اگر هر فایلی از «منبع حقیقت» بخش ۶ عوض شد، همان تغییر باید
> `docs/ANTIGRAVITY-VPN.md` و `.claude/skills/antigravity-vpn/SKILL.md` را هم
> به‌روز کند.

---

## ۱. چه چیزی پوشش داده می‌شود

### دامنه‌های محافظت‌شده (kill switch)

این‌ها در `ProtectionSettings.antigravityDomains` و در `protection.json` هستند؛
یعنی بدون VPN تأییدشده عبور نمی‌کنند:

```
antigravity.google  antigravity.google.com
antigravity-cli-auto-updater-974169037036.us-central1.run.app
antigravity-ide-auto-updater-974169037036.us-central1.run.app
cloudcode-pa.googleapis.com  daily-cloudcode-pa.googleapis.com
autopush-cloudcode-pa.sandbox.googleapis.com
preprod-daily-cloudcode-pa.sandbox.googleapis.com
aiplatform.googleapis.com  generativelanguage.googleapis.com
alkalimakersuiteapplets.pa.googleapis.com
aicode.googleapis.com  businessaicode.googleapis.com
autopush-aicode.sandbox.googleapis.com  preprod-aicode.sandbox.googleapis.com
play.googleapis.com  iamcredentials.googleapis.com  sts.googleapis.com
cloudshell.googleusercontent.com  cloudworkstations.googleusercontent.com
accounts.google.com  oauth2.googleapis.com  www.googleapis.com
*.cloudworkstations.dev
```

### دامنه‌های مسیر (route فقط، بدون kill switch)

در قانون `Antigravity` در `routes.json` هم این‌ها به `vpn` می‌روند (پیش‌فرض
همه‌چیز VPN است؛ این قانون مستندش می‌کند):

```
aistudio.google.com  oauth2.mtls.googleapis.com  www.gstatic.com  fonts.gstatic.com
safebrowsing.googleapis.com  www.google.com  ogs.google.com  chat.google.com
```

این‌ها بین چند اپ Google مشترک‌اند؛ برای همین kill switch نشده‌اند. اگر VPN قطع
باشد، APIهای اختصاصی Antigravity بسته‌اند و Antigravity کار نمی‌کند، حتی اگر
ورود Google از مسیر دیگری انجام شود.

---

## ۲. CLI `agy` — wrapper

مسیرها:

| مسیر | نقش |
|---|---|
| `~/.local/bin/agy` | wrapper؛ چیزی که ترمینال/Orca اجرا می‌کند |
| `~/.local/bin/agy-real` | باینری واقعی Antigravity CLI |
| `~/.local/guarded/agy-wrapper.sh` | قالب نصب‌شده |
| `~/.local/guarded/bin/repair-agy-wrapper.sh` | ترمیم بعد از آپدیت |
| `~/Library/LaunchAgents/ir.mrbadri.gozar.agy-wrapper.plist` | self-heal با WatchPaths + هر ۵ ثانیه |
| `~/.zshenv` | ترمیم سریع در شروع شل |

رفتار wrapper:

1. اگر `agy-real` نباشد → خطا.
2. اگر guard روشن و مسیریاب بالا باشد → `vpn protected-run agy-real "$@"`.
3. وگرنه → sandbox با `deny network*` (فقط localhost/Unix socket)؛ `agy` اجرا
   می‌شود ولی اینترنت خارجی ندارد.
4. اگر sandbox نبود → اجرا را رد می‌کند.

همچنین `~/.gemini/antigravity-cli/settings.json` مقدار
`"http.proxy": "socks5://127.0.0.1:1080"` دارد؛ ولی OAuth client خود `agy` این
setting را نادیده می‌گیرد (هم برای OAuth و هم برای `loadCodeAssist`/مدل‌ها).
برای همین یک تونل SNI-aware محلی داریم:

### ۲.۱. تونل Google/Antigravity API (SNI)

- ۲۳ هاست محافظت‌شدهٔ Google/Antigravity (از جمله `oauth2.googleapis.com`،
  `daily-cloudcode-pa.googleapis.com`، `aiplatform.googleapis.com`،
  `play.googleapis.com`) در `/etc/hosts` روی `127.0.0.1` هستند
  (بکاپ: `/etc/hosts.before-gozar-google-api-tunnel`).
- سرویس `ir.mrbadri.gozar.sni-tunnel` روی `127.0.0.1:443` گوش می‌دهد؛
  SNI را از TLS ClientHello می‌خواند و همان هاست را از SOCKS محلی
  `127.0.0.1:1080` و VPN رد می‌کند. TLS terminate نمی‌شود؛ گواهی خود Google
  دیده می‌شود.
- فایل‌ها: `scripts/antigravity-guard/sni-tunnel.py` و
  `scripts/antigravity-guard/install-google-tunnel.sh`.
- نصب (یک‌بار، با sudo):
  ```bash
  sudo scripts/antigravity-guard/install-google-tunnel.sh
  ```
- برای اصلاح نصب قبلی، همین فرمان را با `--hosts-only` اجرا کن تا نگاشت‌های
  قدیمی مثل `www.google.com` و `www.gstatic.com` حذف شوند. وقتی VPN خاموش است،
  این هاست‌ها از شبکهٔ فعلی باز می‌شوند.
- بدون این تونل، `agy` مستقیم به Google می‌زند و sandbox خطای
  `connect: operation not permitted` می‌دهد؛ هم در token exchange و هم در
  `loadCodeAssist`/لیست مدل‌ها.

پس `agy` فقط از پراکسی guarded/تونل رد می‌شود. localhost و Unix socketها آزادند
و مهم‌تر: `network-inbound (local ip "localhost:*")` هم لازم است، چون `agy` هنگام
شروع یک listener محلی روی `127.0.0.1:0` باز می‌کند. بدون این rule خطای
`listen tcp 127.0.0.1:0: bind: operation not permitted` می‌دهد.

---

## ۳. استفاده

```bash
agy                 # مثل قبل؛ wrapper خودکار است
agy --version       # باید 1.5.x را چاپ کند
```

- بار اول اگر گفت sign in، خود `agy` را بدون آرگومان اجرا کن و مراحل ورود را
  انجام بده. ورود Google از دامنه‌های route (VPN) رد می‌شود؛ callback روی
  localhost توسط sandbox آزاد است.
- داخل Orca هم در ترمینال `agy` همان wrapper است. اگر Orca خودش agent
  Antigravity را به‌صورت chat اجرا کند و از `agy` استفاده نکند، آن مسیر جدا است
  و ممکن است همچنان خطای location بدهد؛ برای CLI از `agy` استفاده کن.
- مستقیم `~/.local/bin/agy-real` را اجرا نکن؛ آن باینری خام است.

---

## ۴. وب‌سرویس‌ها

- `antigravity.google` و APIهای بالا در Chrome از پراکسی سیستم (Gozar) رد
  می‌شوند و kill switch دارند.
- Chrome policy و ضد لو رفتن IPv6/WebRTC که در `docs/CLAUDE-VPN.md` بخش ۱۰ آمده،
  برای این دامنه‌ها هم لازم است.
- اپ Electron/Antigravity IDE ممکن است مسیر network جدا داشته باشد؛ اگر آن هم
  باید اجباراً از VPN برود، باید مثل `agy` با proxy/sandbox اجرا شود یا TUN
  داشته باشیم. فعلاً CLI و وب پوشش داده شده‌اند.

---

## ۵. تست

```bash
which -a agy                 # -> ~/.local/bin/agy (wrapper)
agy --version
vpn protection show          # باید دامنه‌های Antigravity را ببینی
gozarctl check antigravity.google --json
gozarctl check daily-cloudcode-pa.googleapis.com --json
# هر دو باید "Kill switch" بدهند
```

برای تست عبور از تونل (بدون نیاز به login):

```bash
PORT=$(plutil -extract guarded_proxy_port raw -o - ~/.config/laptop-vpn/router.json)
curl -sS --max-time 8 --noproxy '' --proxy "http://127.0.0.1:$PORT" https://antigravity.google >/dev/null && echo proxy-ok
```

`agy models` بدون login فقط پیام sign in می‌دهد؛ برای تست واقعی، بعد از login
یک `agy -p "hi"` کوتاه بزن و مطمئن شو خطای location نمی‌دهد.

---

## ۶. منبع حقیقت

| فایل | نقش |
|---|---|
| `Sources/GozarCore/Protection.swift` | `antigravityDomains` و `antigravityRouteDomains` |
| `cli/laptop-vpn.d/routes.default.json` | قانون پیش‌فرض Antigravity → vpn |
| `scripts/antigravity-guard/agy-wrapper.sh` | قالب wrapper (repo) |
| `scripts/antigravity-guard/repair-agy-wrapper.sh` | ترمیم (repo) |
| `scripts/antigravity-guard/install.sh` | نصب idempotent |
| `cli/laptop-vpn.d/protection.sh` | پروفایل `vpn protected-run` (outbound + inbound localhost + unix socket) |
| `~/.local/bin/agy` / `agy-real` | wrapper/باینری نصب‌شده |
| `~/.local/guarded/agy-wrapper.sh` / `repair-agy-wrapper.sh` | نسخهٔ نصب‌شده |
| `~/.gemini/antigravity-cli/settings.json` | `http.proxy = socks5://127.0.0.1:1080` برای OAuth |
| `scripts/antigravity-guard/sni-tunnel.py` | تونل SNI برای هاست‌های Google/Antigravity |
| `scripts/antigravity-guard/install-google-tunnel.sh` | نصب root تونل SNI و hosts |
| `/etc/hosts` + `/Library/LaunchDaemons/ir.mrbadri.gozar.sni-tunnel.plist` | نگاشت ۲۳ هاست محافظت‌شده و اجرای دائمی تونل |
| `~/Library/LaunchAgents/ir.mrbadri.gozar.agy-wrapper.plist` | self-heal |
| `~/.config/laptop-vpn/protection.json` | دامنه‌های زندهٔ kill switch |
| `~/.config/laptop-vpn/routes.json` | قانون زندهٔ Antigravity |
| `docs/ANTIGRAVITY-VPN.md` | همین سند |
| `.claude/skills/antigravity-vpn/SKILL.md` | skill عامل‌ها |

---

## ۷. عیب‌یابی

| نشانه | کار |
|---|---|
| `User location is not supported` | مطمئن شو Gozar وصل و guard روشن است، `which -a agy` wrapper را نشان می‌دهد، و دامنه‌های Antigravity در `vpn protection show` هستند. اگر Orca chat است، احتمالاً از `agy` استفاده نمی‌کند؛ CLI را امتحان کن. |
| دامنه‌های داخلی (`git.company.example`، Jira، DevSecOps) داخل sandbox خطای `502` یا `fetch failed` می‌دهند | با `RouterState.swift` جدید، مسیرهای صریح `direct`/`cisco` در `routes.json` روی `guarded_proxy` مستقیم عبور می‌کنند (با شرط فعال‌بودن سشن گارد). اگر `vpn-router` تازه ری‌استارت شده باشد، پورت به‌طور عادی پایدار است؛ فقط اگر پورت قبلی اشغال بوده و پورت عوض شده، نشست فعلی را ببند و دوباره باز کن. جزئیات کامل در `docs/CLAUDE-VPN.md` (بخش ۹). |
| `listen tcp 127.0.0.1:0: bind: operation not permitted` | پروفایل sandbox باید `network-inbound (local ip "localhost:*")` داشته باشد؛ `protection.sh` را آپدیت و Gozar را دوباره نصب کن. |
| `token exchange failed` یا `loadCodeAssist`/`agy models` timeout | تونل SNI و hosts را چک کن: `launchctl print system/ir.mrbadri.gozar.sni-tunnel` و `grep daily-cloudcode-pa /etc/hosts`؛ اگر نبود `sudo install-google-tunnel.sh` را بزن. |
| `failed to construct executor: plan model not specified` | شبکه/مدل‌ها حالا از تونل می‌آیند؛ در TUI `/model` را بزن و یک مدل انتخاب کن، یا `agy --model gemini-4-hydrogen-high` را اجرا کن. |
| `agy: the real Antigravity CLI is missing` | `agy` را دوباره نصب/آپدیت کن، بعد `~/.local/guarded/bin/repair-agy-wrapper.sh` را بزن. |
| بعد از `agy update` محافظت رفت | `launchctl print gui/$(id -u)/ir.mrbadri.gozar.agy-wrapper` و `/tmp/gozar-agy-wrapper.log` را ببین، بعد `install.sh` را دوباره بزن. |
| `agy` باینری خام را اجرا می‌کند | `head -1 ~/.local/bin/agy` باید `#!/bin/sh` و `GOZAR_GUARDED_AGY` داشته باشد؛ repair را بزن. |
| لاگین Google گیر می‌کند | guard/router را چک کن؛ callback localhost آزاد است و `accounts.google.com`/`oauth2.googleapis.com` هم الان در kill switch هستند. |

---

## ۸. نکات

- `agy-real` را مستقیم اجرا نکن و در alias/script از آن استفاده نکن.
- دامنه‌های محافظت‌شده را از `protection.json` حذف نکن؛ تغییر را در repo
  (`Protection.swift` + `routes.default.json`) بده و دوباره apply کن.
- `antigravity.google`/APIها با VPN قطع، بسته می‌مانند؛ این عمدی است.
- اگر Antigravity نسخه/دامنهٔ جدیدی اضافه کرد، از strings باینری/asar استخراج کن
  و همان change سند + skill را به‌روز کن.
