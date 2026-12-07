---
name: gozar
description: Change the settings of Gozar (گذر), the personal laptop VPN on this Mac, through the gozar_mcp tools. Use when the user asks to route a site through the VPN, Cisco or direct, to add or remove a VPN server or subscription, to change the active exit, to look at live traffic or a routing decision, or to fix "this site is going the wrong way" / «این سایت از VPN نره» / «این سایت رو از VPN بفرست» / «سرور اضافه کن» / «گذر» / «vpn لپ‌تاپ». Requires the gozar MCP server to be connected (tools named gozar_*).
---

# گذر (Gozar)

گذر یک VPN شخصی روی مک است: مسیریاب محلی + اپ SwiftUI فارسی. فایل‌های تنظیمات در
`~/.config/laptop-vpn/` هستند و ابزارهای `gozar_*` همان‌ها را می‌خوانند و می‌نویسند.

## قبل از هر تغییر

1. `gozar_status` — اتصال و مسیریاب برقرارند؟
2. `gozar_routes_list` — قانون‌های فعلی. اگر قانونی برای همان سایت هست، همان را عوض کن؛
   قانون تکراری نساز.
3. `gozar_guide` با موضوع `overview` اگر این اولین بار است.

## مدل ذهنی

هر دامنه یک راه دارد: `vpn` (از تونل ما)، `cisco` (VPN شرکت)، `direct` (مستقیم).
هرچه در فهرست نباشد از `vpn` می‌رود. پس فهرست، استثناهاست.

## کارهای رایج

| خواسته | ابزار |
|---|---|
| «این سایت از VPN برود» | `gozar_set_route` با `route: "vpn"` |
| «این سایت مستقیم برود» | `gozar_set_route` با `route: "direct"` |
| «این سایت از Cisco برود» | `gozar_set_route` با `route: "cisco"` |
| «این سایت را از فهرست بردار» | `gozar_set_route` با `route: "none"` |
| «سرور اضافه کن» | `gozar_exit_add` با لینک، یا `gozar_exit_add_ssh` |
| «سرور دیگر را انتخاب کن» | `gozar_exit_use` |
| «چرا این سایت کند است؟» | `gozar_traffic` و `gozar_connections` |
| «چرا از VPN نمی‌رود؟» | `gozar_check` روی همان دامنه |

## قاعده‌ها

- بعد از تغییر، با `gozar_check` تأیید کن که واقعاً از راه درست می‌رود.
- `gozar_apply` فقط وقتی لازم است که پورت‌ها یا سرور فعال عوض شده باشند. مسیرها زنده reload
  می‌شوند و apply یعنی قطع و وصل شدن VPN.
- لینک سرورها رمز دارند: در جواب تکرارشان نکن، فقط شناسه و اسم را بگو.
- اگر دامنه‌های یک سایت را نمی‌دانی، اول `gozar_discover_domains` را بزن.
- خروجی ابزارها JSON است؛ همان را خلاصه کن، دوباره ننویس.

## Kill Switch

Kill Switch داخل `vpn-router` و `vpn` است، نه داخل MCP. بستن `gozar-mcp` آن را خاموش نمی‌کند.
`gozar_status` فهرست `protection` و `protection_ready` را نشان می‌دهد. دامنه‌های Claude
(`claude.ai`، `claude.com`، `anthropic.com`، `claudeusercontent.com`، `claudemcpcontent.com`،
`claude.site`، GrowthBook، Datadog و Sentry) از فهرست پیش‌فرض محافظت می‌آیند و تا نشست تأیید
نشود عبور نمی‌کنند. `gozar_rule_add` در پایان `vpn apply` صدا می‌زند و یک قطع/وصل کوتاه دارد؛
برای تغییر ساده از `gozar_set_route` استفاده کن.

## راهنماهای داخل MCP

`gozar_guide` با یکی از این موضوع‌ها: `overview` · `routes` · `exits` · `connection` ·
`troubleshooting`. همان متن‌ها به‌صورت resource هم هستند: `gozar://skills/routes` و…
