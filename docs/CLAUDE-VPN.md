# Claude CLI فقط از VPN گذر

این سند توضیح می‌دهد چطور مطمئن می‌شویم **Claude Code / Claude CLI** فقط از VPN شخصی
گذر رد می‌شود و اگر VPN تأیید نشده باشد، به اینترنت مستقیم دسترسی ندارد. این تنظیم هم
برای ترمینال است و هم برای Claude CLI داخل Orca.

> **قانون نگه‌داری:** اگر هر فایلی از «فهرست منبع حقیقت» در بخش ۶ عوض شد، همان تغییر
> باید `docs/CLAUDE-VPN.md` و `.claude/skills/claude-vpn/SKILL.md` را هم به‌روز کند.
> سند و skill را کهنه رها نکن.

---

## ۱. چرا این کار لازم است

> **قانون ثابت:** Claude فقط باید از **خروجی آمستردام** گذر (هلند، فعلاً
> `198.51.100.20`) رد شود، همیشه داخل تونل و با Kill Switch روی `guard`. نه
> `direct`، نه اجرا با VPN خاموش، نه خروجی دیگر. اگر IP/موقعیت خروجی آمستردام
> نبود، Claude نباید اجرا شود؛ اول خروجی را درست کن. این قانون بر راحتی و
> سرعت اولویت دارد.

- Claude با IP ایران کار نمی‌کند؛ باید از تونل VPN برود.
- فقط «از VPN برود» کافی نیست: اگر VPN قطع شود، نباید بی‌سر‌و‌صدا مستقیم برود.
- راه‌حل دو لایه است:
  1. **Kill switch دامنه‌ای** در `vpn-router`: دامنه‌های Claude فقط با نشست تأییدشده
     (زمانی + IP خروجی) عبور می‌کنند.
  2. **Wrapper اجرایی** برای `claude`: باینری واقعی را داخل sandbox می‌گذارد تا ترافیک
     خارجی فقط از پراکسی محافظت‌شدهٔ گذر برود؛ اگر گذر در حالت guard نباشد، اینترنت
     خارجی کلاً بسته است.

MCP گذر فقط `protection.json` را می‌خواند و می‌نویسد؛ **اجرای kill switch در MCP نیست**.
بستن `gozar-mcp` یا قطع agent، محافظت را خاموش نمی‌کند.

---

## ۲. معماری

```
claude  (ترمینال یا Orca)
  └─ wrapper
       ├─ اعتبارسنجی پراکسی با vpn protected-run
       └─ اجرای Claude در یک sandbox
            ├─ sandbox: external TCP فقط از guarded proxy 127.0.0.1:<guarded_port>
            ├─ localhost و Unix socket: آزاد (برای hookهای Orca و MCPهای محلی)
            ├─ دسترسی خواندن و نوشتن به claude-patcher بسته است
            ├─ بررسی HTTPS به api.anthropic.com از همین مسیر
            └─ guarded proxy → vpn-router
                 ├─ دامنهٔ محافظت‌شده (protection.json) + نشست تأییدشده → تونل VPN
                 ├─ قانون صریح direct/cisco در routes.json (مثل *.company.example) + نشست تأییدشده → مستقیم / Cisco
                 ├─ بقیهٔ مقصدها (پیش‌فرض vpn) + نشست تأییدشده → تونل VPN
                 └─ بدون نشست تأییدشده → Blocked by kill switch (403)

اگر مسیر آماده نباشد، wrapper قبل از اجرای Claude خطای قابل اقدام می‌دهد.
```

نکته‌ها:

- **دامنه‌های محافظت‌شده بر قانون‌های مسیر اولویت دارند.** حتی اگر در `routes.json`
  قانون `direct` باشد، دامنهٔ محافظت‌شده به `vpn` و kill switch می‌رود.
- **مسیرهای صریح `direct`/`cisco` روی پراکسی guarded هم کار می‌کنند** (مثل `*.company.example`
  برای Git، Jira، Confluence و DevSecOps یا سایت‌های ایرانی)، ولی فقط تا وقتی که سشن گارد
  معتبر باشد؛ دامنه‌های ناشناس یا پیش‌فرض همچنان با kill switch از VPN می‌روند تا نشست
  بدون VPN نتواند درخواست خارجی آزاد بفرستد.
- **پورت `guarded_proxy_port` پایدار است** (در `~/.config/laptop-vpn/guarded.port` ذخیره و
  در `router.json` هم ثبت می‌شود)؛ `vpn-router` هنگام بالا آمدن همان پورت را دوباره می‌گیرد،
  پس نصب مجدد یا ری‌استارت router نشست‌های باز Claude را نمی‌شکند. فقط اگر پورت قبلی توسط
  برنامهٔ دیگری گرفته شده باشد (یا با پورت‌های listen/upstream/control/http یکی شود) یک پورت
  آزاد انتخاب می‌کند و فایل‌ها را به‌روز می‌کند؛ در آن حالت باید نشست‌های قدیمی را دوباره اجرا
  کنی تا `HTTPS_PROXY` جدید را بگیرند.
- **بعد از هر اتصال دوباره، خود تونل نشست گارد را تازه می‌کند.** `run_loop` برای هر
  اتصال یک `tunnel-generation` تازه می‌سازد و `vpn-router` فقط نشستی را قبول می‌کند که
  با همین generation و IP خروجیِ تأییدشده بخواند. `reauthorize_guard` در پس‌زمینه
  همان کاری را می‌کند که `vpn timezone sync` می‌کند: صبر می‌کند پورت تونل بالا بیاید،
  بعد `protection-session` را برای generation تازه می‌نویسد. در فاصلهٔ کوتاه بین قطع و
  برقراری دوباره گارد بسته می‌ماند (fail-closed) و بعد خودش باز می‌شود؛ نیازی به
  `vpn apply` نیست. اگر `vpn status` پیام «Kill Switch session is stale» داد، یعنی این
  همگام‌سازی انجام نشده: `vpn on`.
- **تونلِ مرده خودش ری‌استارت می‌شود.** گاهی نشست SSH زنده و Authenticate است ولی
  فورواردینگ مرده: پورت 1081 وصل می‌شود، ولی هیچ داده‌ای برنمی‌گردد. آن‌وقت همهٔ probeها
  fail می‌شوند، گارد بسته می‌ماند و Claude «Claude stopped before it finished starting»
  یا «Blocked by kill switch» می‌دهد. `watch_tunnel` در `run_loop` هر ۵ ثانیه یک درخواست
  واقعی از داخل SOCKS می‌فرستد؛ بعد از ۴ شکست پشت‌سرهم ssh را می‌کشد، حلقه دوباره وصل
  می‌شود، generation تازه می‌شود و `reauthorize_guard` نشست را خودکار باز می‌کند. تنظیم‌ها:
  `TUNNEL_WATCHDOG_INTERVAL=5`، `TUNNEL_WATCHDOG_TIMEOUT=8`، `TUNNEL_WATCHDOG_FAILURES=4`
  (در لاگ `ssh.log` خط `tunnel watchdog` را ببین).
  هنگام شکست، watchdog سرویس دوم را هم امتحان می‌کند. گارد فقط با تطبیق دقیق IP
  خروجی باز می‌شود و نتیجهٔ دیررس تونل قبلی تأیید تونل تازه را باطل نمی‌کند.
  اگر پیام بازیابی در «نمای کلی» ماند، «اتصال مجدد تونل» را بزن.
- **پراکسی guarded** فقط `HTTP CONNECT` می‌فهمد؛ برای همین wrapper با
  `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY` باینری را به همان پورت می‌فرستد.
- **localhost و Unix socket** عمداً آزادند تا hookهای Orca، پنل agent و MCPهای محلی
  (stdio/Unix socket) داخل sandbox کار کنند. ترافیک خارجی آن‌ها هم فقط از پراکسی
  می‌رود؛ اتصال مستقیم خارجی بسته است.

---

## ۳. دامنه‌ها و IPهای محافظت‌شده

فهرست پیش‌فرض در `Sources/GozarCore/Protection.swift` (و
`cli/laptop-vpn.d/routes.default.json`) است. منبع اصلی این فهرست
[Claude Routing Rules در cleanip.io](https://cleanip.io/en-US/claude/rules) به‌همراه
دامنه‌هایی است که از خود Claude Code و Claude Desktop استخراج شده‌اند.

```
claude.ai  claude.com  anthropic.com  claudeusercontent.com  claudemcpcontent.com
claude.site  claude.app  claude.dev  claude.new  clau.de  anthropic.dev  anthropic.team
claude-staging.ai  claudeacademy.com  chatbotclaude.com  claudepages.dev  claudestudio.com
claudemcpclient.com  ant.dev  antspace.dev

anthropic.auth0.com  anthropic-com.ghost.io  anthropic.com.cdn.cloudflare.net
servd-anthropic-website.b-cdn.net
intercom.io  intercomcdn.com  intercomassets.com  intercom-messenger.com
hcaptcha.com  challenges.cloudflare.com  withpersona.com  yoti.com
r.stripe.com  siftscience.com  fcmtoken.googleapis.com  statsigapi.net  usefathom.com

growthbook.io
us5.datadoghq.com  http-intake.logs.us5.datadoghq.com  http-intake.logs.datadoghq.com
http-intake.logs.datadoghq.eu  browser-intake-us5.datadoghq.com
browser-intake-us3.datadoghq.com  browser-intake-ap1.datadoghq.com
browser-intake-ap2.datadoghq.com  browser-intake-datadoghq.com
browser-intake-datadoghq.eu  browser-intake-ddog-gov.com
us.sentry.io  o1158394.ingest.us.sentry.io
```

IPهای محافظت‌شده (برای اتصال‌هایی که با IP خام می‌آیند):

```
34.8.0.0/16  160.79.104.0/21  153.61.208.0/20  153.61.224.0/22
```

- `claude.ai` شامل همهٔ زیردامنه‌هاست (`api.claude.ai`، `downloads.claude.ai`، …).
- `anthropic.com` شامل `api.anthropic.com`، `console.anthropic.com`، `mcp-proxy.anthropic.com` و… است.
- `claude.com` شامل `code.claude.com`، `config.claude.com`، `mcp.*.claude.com` و… است.
- دامنه‌های `intercom*`، `hcaptcha.com`، `challenges.cloudflare.com`، `withpersona.com`،
  `yoti.com`، `r.stripe.com` و `fcmtoken.googleapis.com` برای ورود/احراز هویت/تأیید Claude
  هستند؛ وقتی VPN قطع است این‌ها هم بسته‌اند. اگر سایت دیگری از همین سرویس‌ها استفاده کند،
  ممکن است در حالت قطع VPN باز نشود؛ این عمدی است.
- Datadog/Sentry فقط هاست‌های تلمتری Claude هستند؛ داشبورد عمومی Datadog عمداً محافظت
  نشده تا وقتی VPN قطع است قفل نشود.
- تنظیمات زنده در `~/.config/laptop-vpn/protection.json` است و مسیریاب آن را زنده reload
  می‌کند. `hosts` (IP/CIDR) در نسخهٔ جدید مسیریاب پشتیبانی می‌شود؛ بعد از آپدیت Gozar و
  ری‌استارت بعدی مسیریاب فعال می‌شود.

---

## ۴. Wrapper و self-heal

### مسیرها

| مسیر | نقش |
|---|---|
| `~/.local/bin/claude` | wrapper برای دستور `claude` در ترمینال |
| `~/.local/bin/claude-real` | باینری واقعی Claude Code (سیم‌لینک به نسخهٔ نصب‌شده) |
| `~/.local/guarded/claude-wrapper.sh` | قالب نصب‌شدهٔ wrapper و مسیر ثابت Orca |
| `~/.local/guarded/bin/repair-claude-wrapper.sh` | ترمیم wrapper بعد از آپدیت Claude |
| `~/Library/LaunchAgents/ir.mrbadri.gozar.claude-wrapper.plist` | اجرای ترمیم با WatchPaths + هر ۵ ثانیه |
| `~/.zshenv` | یک ترمیم سریع در شروع هر شل zsh |

### رفتار wrapper

1. wrapper وجود باینری Claude و sandbox macOS را بررسی می‌کند.
2. بعد از تأیید پراکسی توسط `vpn protected-run`، در sandbox یک درخواست HTTPS بدون
   اعتبارنامه به ریشهٔ API می‌زند. اگر پراکسی گذر به درخواست CONNECT کد ۴۰۳ بدهد،
   wrapper با فاصلهٔ دوثانیه‌ای و در مهلت ۱۵ ثانیه از شروع تست دوباره مسیر را بررسی می‌کند.
   اگر پراکسی خاموش باشد یا بررسی مسیر در نهایت شکست بخورد، wrapper علت و اقدام را
   روی stderr می‌گوید. این بررسی به باقی‌ماندن فایل‌های حالت بعد از خاموشی اعتماد نمی‌کند.
3. پس از تأیید مسیر، Claude در همان sandbox بالا می‌آید.
4. `claude --vpn-check` همین بررسی را بدون شروع Claude انجام می‌دهد. `--version` و
   `--help` حتی در حالت آفلاین داخل sandbox با شبکهٔ بسته کار می‌کنند.

وقتی Claude از داخل همان نشست `claude mcp add` را اجرا کند، wrapper ابتدا محدودیت‌های
شبکه و پوشه را از خود macOS بررسی می‌کند. با تأیید گارد، افزودن MCP داخل همان sandbox
انجام می‌شود. macOS ساخت sandbox دوم را برای فرایند فرزند رد می‌کند.

در مک این کاربر، پوشهٔ `~/Documents/0-code/1-personal/claude-patcher` و زیرپوشه‌هایش
در sandbox برای Claude و فرایندهای فرزندش قابل خواندن و نوشتن نیستند. فهرست‌کردن پوشهٔ
والد هم بسته است. پوشه‌های همسایه از مسیر مستقیم خودشان قابل دسترسی‌اند. شروع Claude
از داخل پوشهٔ محافظت‌شده با پیام `This folder is excluded from Claude Code` متوقف می‌شود.
نشست‌های از قبل باز باید برای گرفتن sandbox جدید دوباره اجرا شوند.

### self-heal

Claude Code هنگام آپدیت، `~/.local/bin/claude` را با سیم‌لینک/باینری جدید عوض می‌کند.
دو مکانیزم wrapper را برمی‌گردانند:

- launchd agent: `WatchPaths` روی `~/.local/bin/claude` + `RunAtLoad` + هر ۵ ثانیه.
- بلوک ترمیم در `~/.zshenv` برای هر شل zsh.

repair این کارها را می‌کند:

- نسخهٔ جدید را به `claude-real` منتقل/لینک می‌کند (فقط فایل اجرایی و غیرخالی).
- اگر لازم شد، جدیدترین نسخهٔ سالم را از `~/.local/share/claude/versions` انتخاب می‌کند.
- wrapper را از قالب دوباره می‌سازد.
- با یک lock از اجرای هم‌زمان چند repair جلوگیری می‌کند.

---

## ۵. استفاده

### ترمینال

```bash
claude
```

- بار اول اگر گفت `Not logged in` داخل Claude بزن:
  ```text
  /login
  ```
- `claude-personal` و `claude-work` هم مثل قبل کار می‌کنند (به همان wrapper می‌رسند).

### Orca

- در ترمینال Orca هم `claude` بزن؛ همان wrapper استفاده می‌شود.
- در **Settings → Agents → Claude → Command** مسیر مطلق
  `~/.local/guarded/claude-wrapper.sh` را وارد کن تا چت داخلی از مسیر ثابتی استفاده کند
  که به جایگزینی `~/.local/bin/claude` هنگام به‌روزرسانی وابسته نیست.
- اگر از agent با حالت CLI استفاده می‌کنی، Orca با login shell اجرا می‌کند و به wrapper
  می‌رسد.
- Orca یک **تابع شل** به نام `claude` تزریق می‌کند (برای پروفایل/`CLAUDE_CONFIG_DIR`).
  این طبیعی است و انتهای تابع `command claude` است که به wrapper می‌رسد.
  برای دیدن باینری واقعی:
  ```bash
  whence -p claude      # باید /Users/…/.local/bin/claude باشد
  type -a claude
  ```

### پیش‌نیاز استفاده

- Gozar وصل باشد و Kill Switch روی `guard` باشد:
  ```bash
  vpn protection show
  ```
  یا از MCP: `gozar_status` و `protection_ready: true`.
- **مستقیم `claude-real` را اجرا نکن**؛ آن باینری خام است و از محافظت رد نمی‌شود.
- `claude update` / `claude install` مشکلی ایجاد نمی‌کند؛ self-heal بعدش wrapper را
  برمی‌گرداند.

---

## ۶. فهرست منبع حقیقت

| فایل | چه چیزی را تعیین می‌کند |
|---|---|
| `Sources/GozarCore/Protection.swift` | فهرست پیش‌فرض `claudeDomains` و `claudeHosts` |
| `Sources/vpn-router/RouterState.swift` | اعمال kill switch، تفکیک `direct`/`cisco` روی `guarded_proxy` و اعتبارسنجی سشن |
| `cli/laptop-vpn.d/protection.sh` | `cmd_protected_run`، پروفایل sandbox، `NO_PROXY` |
| `cli/laptop-vpn.sh` | همگام‌سازی خودکار گارد بعد از اتصال دوباره، یادداشت stale در `vpn status` و آزادسازی پورت از فرایندهای یتیم همین Gozar |
| `cli/laptop-vpn.d/routes.default.json` | قانون پیش‌فرض Claude → vpn + hosts (CIDR) |
| `https://cleanip.io/en-US/claude/rules` | منبع اصلی دامنه‌ها و IPهای Claude |
| `scripts/claude-guard/claude-wrapper.sh` | قالب wrapper (منبع repo) |
| `scripts/claude-guard/repair-claude-wrapper.sh` | منطق ترمیم (منبع repo) |
| `scripts/claude-guard/install.sh` | نصب idempotent روی مک |
| `~/.local/bin/claude` | wrapper نصب‌شده (کپی قالب) |
| `~/.local/bin/claude-real` | باینری واقعی Claude |
| `~/.local/guarded/claude-wrapper.sh` | قالب نصب‌شده |
| `~/.local/guarded/bin/repair-claude-wrapper.sh` | repair نصب‌شده |
| `~/Library/LaunchAgents/ir.mrbadri.gozar.claude-wrapper.plist` | launchd self-heal |
| `~/.config/laptop-vpn/protection.json` | فهرست زندهٔ محافظت (domains + hosts) |
| `~/.config/laptop-vpn/routes.json` | قانون زندهٔ مسیر Claude + hosts |
| `/etc/pf.conf` | بلاک IPv6 خارجی (ضد لو رفتن IPv6) |
| `/Library/LaunchDaemons/ir.mrbadri.gozar.ipv6block.plist` | فعال‌نگه‌داشتن بلاک IPv6 بعد از ری‌استارت |
| `roles/phone_vpn/tasks/egress.yml` + `vpnuser-ipv6-block.service.j2` | بلاک IPv6 سمت سرور برای کاربر vpnuser |
| `vpnuser-ipv6-block.service` روی egress | اجرای `ip6tables --uid-owner vpnuser` در boot |
| `/Library/Managed Preferences/$USER/com.google.Chrome.plist` | سیاست `WebRtcIPHandling=disable_non_proxied_udp` برای Chrome |
| `docs/ANTIGRAVITY-VPN.md` | Antigravity CLI/web از همین kill switch |
| `docs/LAPTOP-VPN.md` | توضیح کاربری گذر و kill switch |
| `docs/GOZAR-GUARD-STALE-SESSION.md` | باگ نشست گارد پس از اتصال دوباره (تشخیص، اصلاح، تأیید) |
| `docs/MCP.md` | رفتار MCP و استقلال kill switch |
| `.claude/skills/claude-vpn/SKILL.md` | skill عامل‌ها برای همین موضوع |

---

## ۷. نصب و تغییر

### نصب/به‌روزرسانی wrapper

```bash
scripts/claude-guard/install.sh
```

این اسکریپت idempotent است: قالب‌ها را نصب می‌کند، باینری واقعی را حفظ می‌کند، plist را
می‌سازد/لود می‌کند و در صورت نبود، بلوک ترمیم `.zshenv` را اضافه می‌کند.

### بعد از تغییر `protection.sh`

```bash
scripts/install.sh     # build + نصب Gozar.app
vpn down && vpn on                     # کد تونل فقط با اتصال دوباره بارگذاری می‌شود
```

### بعد از تغییر فهرست دامنه‌ها یا IPها

```bash
gozarctl protection-set true <DOMAINS…> [host:IP_OR_CIDR…]
gozarctl add-to Claude vpn <DOMAINS…>
```

- `protection-set` هم دامنه و هم `host:IP_OR_CIDR` را قبول می‌کند.
- `add-to` برای CIDR نیست؛ IP/CIDR را در `hosts` قانون Claude در `routes.json` بگذار
  (یا `routes.default.json` را عوض کن).
- بعد از آپدیت Gozar و ری‌استارت بعدی مسیریاب، `hosts` در kill switch هم اعمال می‌شود.

سپس `scripts/install.sh` را بزن و این سند + skill را به‌روز کن.

### قانون تغییر

اگر یکی از این‌ها عوض شد:

- فهرست دامنه‌ها
- پروفایل sandbox / `NO_PROXY`
- مسیر یا منطق wrapper/repair/launchd
- رفتار Orca
- بلاک IPv6 در pf یا LaunchDaemon آن
- بلاک IPv6 سمت egress (`phone_vpn_block_ipv6` / `vpnuser-ipv6-block`)
- سیاست WebRTC در Chrome

باید در **همان change**:

1. `docs/CLAUDE-VPN.md` را به‌روز کنی.
2. `.claude/skills/claude-vpn/SKILL.md` را به‌روز کنی.
3. اگر به رفتار کاربر مربوط است، `docs/LAPTOP-VPN.md` و `docs/MCP.md` را هم به‌روز کنی.
4. تست‌های بخش ۸ را اجرا کنی.

---

## ۸. تست و تأیید

```bash
whence -p claude                 # -> /Users/…/.local/bin/claude
claude --version                 # باید نسخه را چاپ کند
vpn protection show              # guard + فهرست دامنه‌ها
gozar_status                     # protection_ready: true (از MCP)
```

تست عبور از پراکسی guarded و **تأیید خروجی آمستردام**:

```bash
claude --vpn-check    # مسیر را تأیید و پنجرهٔ نشست guard را باز می‌کند
PORT=$(plutil -extract guarded_proxy_port raw -o - ~/.config/laptop-vpn/router.json)
curl -sS --max-time 8 --noproxy '' --proxy "http://127.0.0.1:$PORT" https://ipinfo.io/json
# الزامی: "ip": "198.51.100.20"، "city": "Amsterdam"، "country": "NL"
```

پراکسی guarded فقط تا چند ثانیه بعد از preflight نشست تأییدشده را قبول می‌کند؛
پس `claude --vpn-check` را بلافاصله قبل از curl اجرا کن (یا از داخل یک نشست
زندهٔ Claude). اگر IP/شهر/کشور چیز دیگری بود، Claude نباید اجرا شود تا خروجی
اصلاح شود.

### کارت «Claude · Kill Switch» در برنامهٔ گذر

در «نمای کلی» برنامه، کارت «Claude · Kill Switch» وضعیت زندهٔ همین مسیر را نشان می‌دهد:

| مورد | معنی |
| --- | --- |
| باز / بسته | `protection_ready` مسیریاب؛ «باز» یعنی پراکسی guarded نشست تأییدشده را قبول می‌کند. |
| نشست تأییدشده | IP و منطقهٔ زمانیِ آخرین تأیید؛ ✓ یعنی نشست با تونل فعلی (generation) هم‌خوان است. |
| پورت گارد | پورت `127.0.0.1` که Claude از آن عبور می‌کند (پایدار، پیش‌فرض ۵۳۰۸۰). |
| سلامت تونل | تأخیر و افت پروب `tunnel`؛ افت ≥ ۱٪ یا تأخیر بالا نارنجی می‌شود. |
| ری‌استارت خودکار | تعداد ری‌استارت watchdog تونل از آخرین اتصال. |
| تست اتصال محافظت‌شده | درخواست واقعی HTTPS به `api.anthropic.com` از پورت گارد؛ هر پاسخ HTTP (مثلاً ۴۰۱) یعنی گارد باز است. |

تست بسته‌بودن مسیر مستقیم داخل sandbox:

```bash
vpn protected-run /usr/bin/curl -sS --max-time 5 --noproxy '*' https://api.ipify.org
# باید fail شود (DNS/network denied)
```

تست localhost و Unix socket (برای Orca hooks/MCP):

```bash
vpn protected-run /usr/bin/curl -sS --max-time 2 http://127.0.0.1:18888/   # اگر سرور محلی بالا باشد
```

تست خودکار پروژه:

```bash
swift test
scripts/e2e.sh
```

برای دیدن اینکه Claude داخل Orca با پراکسی بالا آمده:

```bash
ps eww -p <claude-pid> | tr ' ' '\n' | grep -E '^(HTTP_PROXY|HTTPS_PROXY|NO_PROXY)='
```

---

## ۹. عیب‌یابی

| نشانه | معنی / کار |
|---|---|
| `Not logged in · Please run /login` | مشکل احراز هویت است، نه wrapper. داخل Claude `/login` بزن. باینری خام/بدون wrapper هم اگر لاگین نباشد همین را می‌گوید. |
| `Claude VPN (Gozar): Claude Code is missing …` | Claude Code را دوباره نصب کن و در صورت نیاز repair را بزن: `~/.local/guarded/bin/repair-claude-wrapper.sh`. |
| `The VPN is off or still starting` یا `The guarded proxy is not listening` | در گذر روی اتصال بزن. بعد از آماده‌شدن، `claude --vpn-check` را اجرا کن. |
| `Kill Switch blocked the connection` | اول `vpn status` را ببین. اگر پیام «Kill Switch session is stale» داد، `vpn on` بزن تا نشست گارد با generation تازه ساخته شود (`vpn apply` تونل را دوباره وصل نمی‌کند). اگر stale نبود، یعنی تأیید IP خروجی رد شده (probe هر ~۴ ثانیه، تا ۴ probe هم‌زمان، با پنجرهٔ ۱۵ ثانیه‌ای): خروجی کند یا ناپایدار است؛ چند ثانیه صبر و تلاش دوباره. جزئیات: `docs/GOZAR-GUARD-STALE-SESSION.md`. |
| در Orca «Claude hit a temporary problem and is retrying… Last error: unknown» تکرار می‌شود | همین `Blocked by kill switch` است که wrapper با backoff دوباره می‌فرستد. `vpn status` را ببین و `docs/GOZAR-GUARD-STALE-SESSION.md` را بخوان. |
| در Orca «Claude stopped before it finished starting» | معمولاً تونلِ مرده است: ssh زنده ولی فورواردینگ قطع. `watch_tunnel` حداکثر ~۱ دقیقه خودش ری‌استارت می‌کند؛ در `ssh.log` دنبال `tunnel watchdog` بگرد. اگر برنگشت: `vpn down && vpn on`. |
| `vpn on` بی‌صدا گیر می‌کند (بدون هیچ خروجی) | macOS برای تغییر time zone دیالوگ admin نشان می‌دهد (`osascript … with administrator privileges`)؛ تأییدش کن. الان اول `sudo -n` امتحان می‌شود، پس اگر sudo timestamp تازه داشته باشی دیالوگ نمی‌آید. |
| `enable the kill switch before running a protected command` | Kill Switch گذر را فعال کن. |
| دامنه‌های داخلی شرکت (`git.company.example`، `dkjira`، `devsecops` و MCPهایشان) از مک باز می‌شوند ولی داخل Claude خطای `CONNECT tunnel failed, response 502` یا `fetch failed` می‌دهند | دو حالت دارد: (۱) در نسخه‌های قدیمی `vpn-router`، `guarded_proxy` قوانین `direct`/`cisco` را نادیده می‌گرفت و ترافیک داخلی را از VPN می‌فرستاد (`RouterState.swift` اصلاح شده؛ اگر باینری قدیمی است با `install.sh` به‌روز و ری‌استارت کن). (۲) اگر `vpn-router` ری‌استارت شده و پورت قبلی‌اش در آن لحظه اشغال بوده، `guarded_proxy_port` عوض شده و نشست قدیمی Claude هنوز به پورت قبلی وصل است؛ نشست Claude (و MCPهایش) را ببند و دوباره باز/Resume کن. (در حالت عادی پورت پایدار است و ری‌استارت router نشست‌های باز را نمی‌شکند.) |
| hookهای Orca یا MCPهای محلی گیر می‌کنند | پروفایل sandbox باید `localhost:*` و `remote unix-socket` را آزاد بگذارد. این دو را از `protection.sh` حذف نکن. |
| بعد از آپدیت Claude، محافظت از کار افتاد | `launchctl print gui/$(id -u)/ir.mrbadri.gozar.claude-wrapper` و لاگ `/tmp/gozar-claude-wrapper.log` را ببین؛ بعد `install.sh` را دوباره بزن. |
| `claude` به‌جای wrapper باینری واقعی را اجرا می‌کند | `whence -p claude` و `head -1 ~/.local/bin/claude` را چک کن؛ باید `#!/bin/sh` و marker `GOZAR_GUARDED_CLAUDE` باشد. repair را بزن. |
| IP خروجی عوض شده / دامنه‌ها بسته‌اند | در اپ «همگام‌سازی دوباره» یا `vpn timezone sync`؛ kill switch به زمان و IP تأییدشده وابسته است. |
| تست leak هنوز IPv6 یا WebRTC نشان می‌دهد | Chrome را کامل restart کن و `chrome://policy` را چک کن؛ با `sudo pfctl -s rules` باید `block drop out quick inet6` را ببینی. اگر IPv6 خروجی `2a13:…` بود، یعنی سمت egress باز است: `systemctl status vpnuser-ipv6-block` و `ip6tables -S OUTPUT` روی egress. اگر تست در Safari یا مرورگر داخلی Orca است، سیاست Chrome روی آن اثر ندارد. |
| تماس native قطع است | سیاست Chrome فقط مرورگر را می‌گیرد؛ برای Zoom/Teams دسکتاپ باید TUN با خروجی UDP-capable اضافه شود. |

---

## ۱۰. IPv6 و WebRTC — ضد لو رفتن IP

پراکسی گذر فقط **TCP روی IPv4** را حمل می‌کند. دو راه فرار باقی می‌ماند:

1. **IPv6**: دو مسیر جدا دارد: (الف) بعضی tunل‌های دیگر (مثلاً Cisco) روی مک default route
   IPv6 می‌گذارند؛ (ب) خودِ پراکسی روی سرور خارج می‌تواند مقصد IPv6 را از IPv6 سرور رد کند.
   نتیجه در هر دو: IPv4 از CZ/NL و IPv6 از HK.
2. **WebRTC**: مرورگر برای STUN/TURN از UDP مستقیم استفاده می‌کند و پراکسی SOCKS آن را
   نمی‌بیند؛ نتیجه: IP واقعی/شبکهٔ دیگر در صفحه لو می‌رود.

### ۱۰.۱. بستن IPv6 خارجی با pf

در `/etc/pf.conf`، بعد از `dummynet-anchor` و **قبل از** anchorهای Cisco، این بلوک اضافه شده است:

```
# GOZAR IPV6 BLOCK
pass out quick inet6 to ::1
pass out quick inet6 to fe80::/10
pass out quick inet6 to ff00::/8
block drop out quick inet6 from any to any
```

- فقط loopback، link-local و multicast آزادند؛ بقیهٔ IPv6 drop می‌شود.
- بکاپ قبل از تغییر: `/etc/pf.conf.before-gozar-ipv6`
- برای ماندگاری بعد از ری‌استارت:
  `/Library/LaunchDaemons/ir.mrbadri.gozar.ipv6block.plist` که `pfctl -E -f /etc/pf.conf`
  را در boot اجرا می‌کند.
- نتیجه: claude.ai و مرورگر مجبورند IPv4 استفاده کنند؛ تست leak می‌گوید
  `IPv6 exit: no IPv6 (claude.ai will use IPv4)`.

بازگردانی (اگر واقعاً IPv6 لازم شد):

```bash
sudo cp -p /etc/pf.conf.before-gozar-ipv6 /etc/pf.conf
sudo pfctl -f /etc/pf.conf
sudo launchctl bootout system/ir.mrbadri.gozar.ipv6block
```

### ۱۰.۲. بستن IPv6 سمت سرور (vpnuser)

بستن IPv6 روی مک کافی نیست: اگر مرورگر یک مقصد IPv6-only را به SOCKS بدهد، `sshd` روی
egress با IPv6 سرور به آن وصل می‌شود و تست، IPv6 سرور را می‌بیند (همان `2a13:…:ba5e` در HK).
برای همین، روی egress خروجی IPv6 کاربر `vpnuser` بسته شده است:

- سرویس `vpnuser-ipv6-block.service` با
  `ip6tables -I OUTPUT 1 -m owner --uid-owner vpnuser -j REJECT`
- فقط کاربر `vpnuser` (همان SOCKS لپ‌تاپ/گوشی) بسته است؛ tinyproxy و Xray دست‌نخورده‌اند.
- منبع repo: `roles/phone_vpn/tasks/egress.yml`،
  `roles/phone_vpn/templates/vpnuser-ipv6-block.service.j2` و پیش‌فرض
  `phone_vpn_block_ipv6: true`. روی egress-box فعلی هم نصب و فعال شد.
- بعد از هر egress swap باید playbook این role را اجرا کند؛ وگرنه تست دوباره IPv6 نشان می‌دهد.

تست:

```bash
# باید fail شود
curl -sS --max-time 10 --noproxy '' --socks5-hostname 127.0.0.1:1080 https://ipv6.icanhazip.com
# باید IPv4 بدهد
curl -sS --max-time 10 --noproxy '' --socks5-hostname 127.0.0.1:1080 https://api64.ipify.org
```

### ۱۰.۳. محدود کردن WebRTC در Chrome (بدون حذف WebRTC)

پروفایل `scripts/chrome-webrtc.mobileconfig` را باز کن و از
**System Settings → General → Device Management** آن را نصب کن. macOS فایل
`Managed Preferences` را از پروفایل‌های نصب‌شده می‌سازد و ممکن است تغییر دستی
آن را بعد از ری‌استارت حذف کند. پروفایل گذر یک تنظیم Chrome را اعمال می‌کند:

```xml
<key>WebRtcIPHandling</key>
<string>disable_non_proxied_udp</string>
```

- WebRTC فعال می‌ماند و مرورگر می‌تواند برای تماس از پراکسی با TURN/TCP استفاده کند.
- بعد از تغییر، Chrome را کامل ببند و باز کن (یا `chrome://policy` → **Reload policies**).
- بررسی: در `chrome://policy` مقدار `WebRtcIPHandling = disable_non_proxied_udp` دیده می‌شود.
- سیاست روی همهٔ profileهای Chrome همین کاربر اثر دارد؛ در تست با یک Chrome تازه، نتیجه
  ۱۰۰/۱۰۰ و `WebRTC` بدون مشکل بود.

### ۱۰.۴. تماس و جلسه (Meet / Zoom / Teams)

- **تماس داخل مرورگر** (Google Meet، Zoom web، Teams web): با
  `disable_non_proxied_udp` از پراکسی/TURN-TCP رد می‌شود. باید کار کند، ولی ممکن است
  تاخیر بیشتری داشته باشد. WebRTC را دستی غیرفعال نکن.
- **اپ native** (Zoom/Teams/Slack desktop): سیاست Chrome روی آن اثر ندارد. این اپ‌ها
  می‌توانند UDP مستقیم بفرستند و لو بروند. برای تماس native بدون لو رفتن، باید TUN با
  خروجی UDP-capable (مثلاً VLESS/Xray با UDP) اضافه شود؛ خروجی SSH فعلی UDP ندارد.
  تا آن زمان، برای تماس native از همان Wi-Fi/شبکهٔ مورد اعتماد استفاده کن یا TUN جدا بگذار.

### ۱۰.۵. تست سریع

```bash
# IPv6 واقعی باید fail شود
curl -6 -sS --max-time 5 --noproxy '*' 'https://[2606:4700:4700::1111]/'

# IPv4 باید کار کند
curl -4 -sS --max-time 5 --noproxy '*' https://api.ipify.org

# سیاست Chrome
defaults read "/Library/Managed Preferences/$USER/com.google.Chrome.plist" | grep WebRtc
```

صفحهٔ `https://ip-check.leeguoo.com/?lang=en` باید IPv6 را `no IPv6` و WebRTC را بدون
IP عمومی نشان دهد.

---

## ۱۱. نکات امنیتی

- `claude-real` را مستقیم اجرا نکن و در alias/script از مسیر آن استفاده نکن.
- `GOZAR_GUARDED_CLAUDE` را از wrapper حذف نکن؛ repair بر اساس همین marker کار می‌کند.
- در پروفایل sandbox، به‌جای باز کردن کل شبکه، فقط localhost/Unix socket را آزاد
  بگذار. ترافیک خارجی باید از guarded proxy برود.
- دامنه‌های محافظت‌شده را از `protection.json` حذف نکن؛ اگر لازم شد، از مسیر repo
  (`Protection.swift` + `install.sh`) تغییر بده تا با نصب بعدی برنگردد.
- لینک‌های سرور و رمزها را در سند/skill ننویس.
