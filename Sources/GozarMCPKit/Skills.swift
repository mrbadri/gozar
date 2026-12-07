import Foundation

/// The skills shipped inside the MCP server. Agents read these as MCP resources or
/// through the `gozar_guide` tool, so nobody has to guess how Gozar works.
public struct Skill: Equatable {
    public let id: String
    public let title: String
    public let summary: String
    public let markdown: String

    public var uri: String { "gozar://skills/\(id)" }

    public init(id: String, title: String, summary: String, markdown: String) {
        self.id = id
        self.title = title
        self.summary = summary
        self.markdown = markdown
    }
}

public enum Skills {
    public static let all: [Skill] = [overview, routes, exits, connection, troubleshooting]

    public static func named(_ id: String) -> Skill? {
        all.first { $0.id == id.lowercased() }
    }

    public static let overview = Skill(
        id: "overview",
        title: "گذر چیست و چطور با آن کار کنیم",
        summary: "مدل ذهنی گذر، قاعده‌های ایمنی، و ترتیب کارهایی که یک agent باید انجام بدهد.",
        markdown: """
        # گذر — راهنمای agent

        گذر یک VPN شخصی روی مک است: یک تونل به سرور خودت، یک مسیریاب محلی (SOCKS + HTTP)
        که هر دامنه را از راه خودش می‌فرستد، و یک اپ SwiftUI فارسی که همین را نشان می‌دهد.

        این MCP تنظیمات همان نصب را می‌خواند و عوض می‌کند. هیچ چیز جداگانه‌ای نمی‌سازد.

        ## مدل ذهنی

        - **هر سایت یک راه دارد:** `vpn` (از تونل ما)، `cisco` (از VPN شرکت، وقتی وصل است)،
          `direct` (هیچ‌وقت از تونل ما نه).
        - **هرچه در فهرست نباشد از `vpn` می‌رود.** پس فهرست، استثناهاست نه کل اینترنت.
        - **یک سرور خروج فعال** در هر لحظه؛ بقیه در فهرست می‌مانند.
        - **دو فایل تنظیمات** زیر `~/.config/laptop-vpn/`: `routes.json` (کدام سایت از کجا)
          و `connection.json` (پورت‌ها و حالت مسیریاب). `exits.json` سرورها و اشتراک‌ها.
        - **دو پردازه:** `gozarctl` (خواندن/نوشتن تنظیمات، بدون شبکه) و `vpn` (وصل شدن،
          اعمال کردن، وضعیت). MCP هر دو را صدا می‌زند.

        ## قاعده‌های ایمنی

        1. **قبل از تغییر، وضعیت را بخوان.** `gozar_status` و `gozar_routes_list`.
        2. **کم و دقیق تغییر بده.** یک دامنه، یک قانون — نه بازنویسی کل فایل.
        3. **بعد از تغییر، نتیجه را بررسی کن.** `gozar_check` روی همان دامنه.
        4. **`gozar_apply` را بی‌دلیل صدا نزن.** اگر VPN وصل است، apply یعنی یک بار قطع و وصل.
           مسیرها خودشان زنده reload می‌شوند؛ apply فقط برای تغییر پورت‌ها یا سرور فعال لازم است.
        5. **رمز و لینک را جایی ننویس.** لینک‌های VLESS/VMess حاوی کلید هستند؛ در متن جواب
           تکرارشان نکن.

        ## ابزارها در یک نگاه

        | کار | ابزار |
        |---|---|
        | وضعیت اتصال و مسیریاب | `gozar_status` |
        | فهرست قانون‌ها | `gozar_routes_list` |
        | یک سایت از کجا می‌رود | `gozar_check` |
        | یک سایت را از راه دیگر بفرست | `gozar_set_route` |
        | قانون جدید با اسم | `gozar_rule_add` |
        | تغییر/حذف/جابه‌جایی قانون | `gozar_rule_edit` · `gozar_rule_delete` · `gozar_rule_move` |
        | سرورها و اشتراک‌ها | `gozar_exits_list` · `gozar_exit_add` · `gozar_exit_use` · `gozar_exit_remove` |
        | آزمایش سرور | `gozar_exit_test` |
        | دامنه‌های یک سایت | `gozar_discover_domains` |
        | تنظیمات محلی | `gozar_connection_get` · `gozar_connection_set` |
        | اعمال کردن | `gozar_apply` |
        | ترافیک زنده | `gozar_traffic` |
        | همین راهنماها | `gozar_guide` |

        ## مسیرهای راهنما

        `gozar://skills/routes` · `gozar://skills/exits` · `gozar://skills/connection` ·
        `gozar://skills/troubleshooting`
        """
    )

    private static let routes = Skill(
        id: "routes",
        title: "مسیرها: کدام سایت از کدام راه",
        summary: "شکل routes.json، معنی route و without_cisco، و نحوهٔ نوشتن دامنه و host.",
        markdown: """
        # مسیرها

        فایل: `~/.config/laptop-vpn/routes.json`. کل ساختار یک فهرست `rules` است.

        ```json
        {
          "rules": [
            {
              "name": "YouTube",
              "route": "vpn",
              "domains": ["youtube.com", "youtu.be"]
            },
            {
              "name": "کار",
              "route": "cisco",
              "without_cisco": "direct",
              "domains": ["company.example"],
              "note": "از VPN شرکت، و وقتی وصل نیست مستقیم"
            }
          ]
        }
        ```

        ## کلیدهای هر قانون

        | کلید | معنی |
        |---|---|
        | `name` | اسم قانون، فقط برای خواندن و پیدا کردن |
        | `route` | `vpn` · `cisco` · `direct` |
        | `without_cisco` | فقط با `route: cisco`: وقتی Cisco وصل نیست `vpn` یا `direct` (پیش‌فرض `direct`) |
        | `enabled` | `false` = قانون خاموش، بدون حذف کردن |
        | `note` | یادداشت آزاد. JSON کامنت ندارد، پس یادداشت اینجاست |
        | `domains` | فهرست دامنه |
        | `hosts` | فهرست اسم دقیق، IP یا رنج CIDR |

        هر قانون باید `name` و دست‌کم یکی از `domains` یا `hosts` را داشته باشد.

        ## شکل نوشتن دامنه

        - `"youtube.com"` → خودش و همهٔ زیردامنه‌ها (`www.youtube.com`, `m.youtube.com`, …)
        - `"*.company.example"` → فقط زیردامنه‌ها، نه خود `company.example`
        - `"ir"` یا `"*.ir"` → همهٔ دامنه‌های `.ir`
        - آدرس کامل هم قبول است و خودش تمیز می‌شود:
          `"https://www.youtube.com/watch?v=x"` → `youtube.com`

        ## شکل نوشتن host

        - اسم دقیق: `"corp-mgmt01"` (بدون زیردامنه)
        - IP: `"192.168.1.10"`
        - رنج: `"10.0.0.0/8"` — فقط مسیریاب آن را می‌فهمد
        - `"*.example.com"` هم به‌عنوان host قبول است

        ## وقتی چند قانون جور می‌شود

        `hosts` بر `domains` می‌چربد؛ و بین دامنه‌ها دقیق‌ترین (طولانی‌ترین) برنده است.
        macOS نمی‌تواند یک زیردامنه را به VPN برگرداند اگر دامنهٔ مادرش `direct` باشد؛
        پس `direct` را روی دامنهٔ مادر بگذار، نه روی زیردامنه.

        ## مثال‌های کاربردی

        ```
        gozar_set_route  sites: ["snapp.ir"]        route: "direct"
        gozar_set_route  sites: ["claude.ai"]       route: "vpn"
        gozar_set_route  sites: ["old-thing.com"]   route: "none"   # از فهرست حذف شو
        gozar_rule_add   name: "بانک‌ها"  route: "direct"  sites: ["bank.example", "*.bank.example"]
        gozar_rule_edit  name: "بانک‌ها"  without_cisco: "direct"  enabled: "true"
        ```

        `gozar_set_route` با `route: "none"` دامنه را از همهٔ قانون‌ها برمی‌دارد؛ بعد از آن
        از تونل ما می‌رود (چون پیش‌فرض `vpn` است).

        ## بعد از تغییر

        مسیریاب فایل را خودش می‌خواند و زنده reload می‌کند. `gozar_apply` لازم نیست،
        ولی اگر خواستی مطمئن شوی، `gozar_check` را روی همان دامنه صدا بزن.
        """
    )

    private static let exits = Skill(
        id: "exits",
        title: "سرورهای خروج و اشتراک‌ها",
        summary: "افزودن لینک VLESS/VMess/Trojan/Shadowsocks، SSH، اشتراک، انتخاب و آزمایش سرور.",
        markdown: """
        # سرورهای خروج

        فایل: `~/.config/laptop-vpn/exits.json`. یک سرور فعال (`active`) و بقیه در فهرست.

        ## چه چیزی قبول است

        - **لینک V2Ray:** `vless://`, `vmess://`, `trojan://`, `ss://` — همان چیزی که پنل
          یا اشتراک می‌دهد. Xray همراه اپ است، پس هیچ‌چیز اضافه لازم نیست.
        - **SSH:** `ssh://user@host:port` — با `ssh -D` یک SOCKS می‌سازد. برای سرور SSH
          رمز لازم است و در Keychain مک ذخیره می‌شود.
        - **اشتراک:** یک URL که فهرست لینک برمی‌گرداند. با `gozar_subscription_update`
          تازه‌اش کن.

        ## ابزارها

        | کار | ابزار |
        |---|---|
        | فهرست | `gozar_exits_list` |
        | افزودن لینک | `gozar_exit_add` — `links: ["vless://…"]`, اختیاری `name` |
        | افزودن SSH | `gozar_exit_add_ssh` — `host`, `port`, `user`, اختیاری `name`, `password` |
        | انتخاب | `gozar_exit_use` — `id` |
        | حذف | `gozar_exit_remove` — `id` |
        | تغییر اسم | `gozar_exit_rename` — `id`, `name` |
        | آزمایش | `gozar_exit_test` — `ids` یا `all: true`, `seconds` |
        | اشتراک | `gozar_subscription_add` · `gozar_subscription_update` · `gozar_subscription_remove` |

        ## نکته‌ها

        - **لینک حاوی کلید است.** در جواب‌ها بازنویسی‌اش نکن؛ فقط شناسه و اسم را بگو.
        - **`gozar_exit_test` شبکه واقعی می‌زند** و چند ثانیه طول می‌کشد. `seconds` پیش‌فرض ۸.
        - **عوض کردن سرور فعال روی اتصال باز اثر ندارد** تا `gozar_apply` بزنی.
        - **برای SSH، رمز:** اگر `password` بدهی، در Keychain با سرویس `gozar-ssh` ذخیره
          می‌شود. اگر نه، خودت در اپ یا ترمینال وارد کن.
        - **مونیتورینگ Grafana** اختیاری است و به کار این ابزارها مربوط نیست.
        """
    )

    private static let connection = Skill(
        id: "connection",
        title: "تنظیمات محلی و حالت مسیریاب",
        summary: "پورت‌ها، حالت مسیریاب، و این‌که چه زمانی apply لازم است.",
        markdown: """
        # تنظیمات محلی

        فایل: `~/.config/laptop-vpn/connection.json`.

        ```json
        {
          "relay": { "host": "…", "port": 22, "user": "…" },
          "local_socks_port": 1080,
          "router": { "enabled": true, "upstream_port": 1081, "control_port": 1090 }
        }
        ```

        - `relay` — سرور ایران که تونل از آن رد می‌شود. رمز در Keychain است، نه اینجا.
        - `local_socks_port` — پورت SOCKS محلی. با `router.enabled` برابر است با پورت خود مسیریاب.
        - `router.upstream_port` — پورت SOCKS داخلی که مسیریاب به آن وصل می‌شود.
        - `router.control_port` — API محلی مسیریاب (فقط 127.0.0.1، با توکن).
        - سه پورت باید متفاوت و بین ۱۰۲۴ تا ۶۵۵۳۵ باشند.

        ## ابزارها

        - `gozar_connection_get` — همین فایل را با مقدارهای پیش‌فرض نشان می‌دهد.
        - `gozar_connection_set` — `router_enabled`، `local_socks_port`، `upstream_port`،
          `control_port`، `relay_host`، `relay_port`، `relay_user`.

        ## چه زمانی apply لازم است

        | تغییر | apply لازم؟ |
        |---|---|
        | مسیرها (`routes.json`) | نه — مسیریاب زنده reload می‌کند |
        | سرور فعال | بله، برای این‌که تونل با سرور تازه بالا بیاید |
        | پورت‌ها یا حالت مسیریاب | بله |
        | `relay` | بله |

        `gozar_apply` اگر وصل باشی یک بار قطع و وصل می‌کند. اگر مطمئن نیستی، اول بپرس.
        """
    )

    private static let troubleshooting = Skill(
        id: "troubleshooting",
        title: "وقتی چیزی کار نمی‌کند",
        summary: "علامت‌ها و کارهایی که واقعاً جواب می‌دهند.",
        markdown: """
        # عیب‌یابی

        اول `gozar_status` را بخوان. اگر `stopped` یا `error` داشت، از همان‌جا شروع کن.

        | علامت | معنی | کار |
        |---|---|---|
        | `connected: false` | تونل بالا نیست | `gozar_apply` یا در اپ «وصل شو» |
        | `proxy: false` با `connected: true` | مک از پروکسی استفاده نمی‌کند | `gozar_apply` |
        | `stopped: "…"` | حلقهٔ اتصال خودش را متوقف کرده | پیام را بخوان؛ اغلب host key عوض شده |
        | `host key changed` | سرور عوض شده یا کلید تازه دارد | `vpn reset-hostkey` در ترمینال |
        | `router: false` | حالت مسیریاب خاموش است | `gozar_connection_set router_enabled: true` بعد `gozar_apply` |
        | سایت از راه اشتباه می‌رود | قانون دقیق‌تری برنده شده | `gozar_check` روی همان host |
        | `gozarctl was not found` | MCP جای نصب را پیدا نکرده | `GOZAR_MCP_GOZARCTL` را ست کن |

        ## چیزهایی که با MCP عوض نمی‌شوند

        - رمزها و توکن‌ها (Keychain).
        - فایل‌های سیستمی پروکسی مک؛ آن‌ها با `vpn apply` و اجازهٔ ادمین به‌روز می‌شوند.
        - اگر Cisco وصل است و مک رمز ادمین می‌خواهد، این کار باید در ترمینال انجام شود.

        ## لاگ‌ها

        - `~/.config/laptop-vpn/ssh.log` — اتصال SSH و Xray.
        - `~/.config/laptop-vpn/router.log` — تصمیم‌های مسیریاب.
        - `gozar_traffic` — دامنه‌های پرمصرف و وضعیت زندهٔ مسیریاب.
        """
    )
}
