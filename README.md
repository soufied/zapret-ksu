# zapret KSU

A KernelSU module and companion Android app that bypass DPI blocking with zapret. It runs nfqws (zapret 1) and nfqws2 (zapret 2), adds an encrypted DNS proxy, and gives you one screen to control all of it.

**Version 1.4.0** · KernelSU · arm64 · Magisk and APatch untested

## Disclaimer

This software is provided "as is", without warranty of any kind. The author is not responsible for how it is used or for any consequences of its use, including blocked access, network problems, data loss or device issues.

The author does not provide help with setup or configuration. If something does not work, it is not the author's responsibility: too many factors can affect the result, such as your mobile operator, firmware, ROM, IPv4/IPv6, DPI behavior, DNS settings, other apps and VPNs.

## Tips

- **Blockcheck.** Run Blockcheck to find a working strategy for your mobile operator.
- **YouTube.** If videos do not load, try the YT WS mode. You can also try a modified YouTube client such as [YT Morphe](https://morphe.software/) or similar.
- **DNS spoofing.** Use DoH to bypass DNS substitution.
- **Telegram.** Use TG WS or a free MTProto proxy.
- **Geo-restricted content.** Use [dns.zapret.moe](https://dns.zapret.moe/) or a similar service. If you use `/etc/hosts`, you can manage entries with [AdAway](https://github.com/AdAway/AdAway).

## Screenshots

<table>
  <tr>
    <td align="center"><img src="screenshots/md3.jpg" width="300" alt="Material 3 theme"><br><sub>Material 3</sub></td>
    <td align="center"><img src="screenshots/lg.jpg" width="300" alt="Liquid Glass theme"><br><sub>Liquid Glass</sub></td>
  </tr>
</table>

## Features

- **Two engines.** nfqws1 (zapret 1, Flowseal 1.10.4 strategies with game filter and ipset) and nfqws2 (zapret 2 engine, Flowseal main strategies and Lua scripts with YouTube WS modes).
- **Smart Mode.** Spots sites that reset or stall and adds them to the host list on its own.
- **Blockcheck.** Tests every strategy against your blocked hosts and ranks the results.
- **Whitelist check.** Shows whether you are on a whitelist network and whether zapret is helping.
- **Per-app routing.** Include or exclude individual apps from the bypass.
- **Host lists.** Toggle services (YouTube, Discord, Instagram, X and more), add custom domains, and edit, import or export any list.
- ~~**VPN Tethering.** Wi-Fi hotspot and USB clients leave directly or through the VPN tunnel. The VPN kill-switch fails closed: when the tunnel or its rules are gone, client traffic is dropped, never sent with the real IP. Optional hiding (carrier provisioning skipped, client TTL) and QUIC blocking for Google and selected apps.~~
- **Encrypted DNS.** A local DoH proxy (dnscrypt-proxy) with redirects for system DNS.
- **TG WS Proxy.** A local Telegram MTProto proxy, optionally shared on your Wi-Fi.
- **Auto network profile.** Separate engine, strategy and interface for Wi-Fi and mobile data.
- **Quick Settings tiles** for zapret, DNS and TG proxy.
- **Backup and restore** of settings, lists and strategies.
- **Logs** with level and text filters.
- **App autoupdate.** On launch, checks GitHub for new releases and pre-releases, downloads the new APK through the module and opens the Android installer. Turn it off or check manually in Settings → Download.
- **Two looks.** Material 3 with wallpaper colors, or Liquid Glass.

## Install

1. Flash `zapret-ksu-module.zip` in the KernelSU manager and reboot.
2. Install the app and grant it root.
3. Open **Tools → Updates** and tap **Update everything**.
4. In **Settings → Engine**, pick an engine and a strategy.
5. On **Home**, tap the orb to start.

## Requirements

- KernelSU with root granted to the app.
- Internet access for the first download.
- `curl` on the device (recommended). Without it, HTTPS certificates are not checked.

## Command line

Run from a root shell:

    sh /data/adb/modules/zapret-ksu/scripts/zapret-ctl.sh status
    sh /data/adb/modules/zapret-ksu/scripts/zapret-ctl.sh start
    sh /data/adb/modules/zapret-ksu/scripts/zapret-ctl.sh stop
    sh /data/adb/modules/zapret-ksu/scripts/zapret-ctl.sh emergency

`emergency` restores the network. Run the script without arguments for the full command list.

## Building

Module, from `module/`:

    zip -r ../zapret-ksu-module.zip . -x "*.git*"

App, from the project root:

    ./build-app.sh              # debug APK
    ./build-app.sh --release    # release APK

Needs JDK 17, 21 or 23, the Android SDK, and build-tools for `apksigner`.

## Credits

zapret KSU stands on the work of these open-source projects. Many thanks to their authors and maintainers.

| Project | Contribution |
| --- | --- |
| [bol-van/zapret](https://github.com/bol-van/zapret) | nfqws, the zapret 1 engine |
| [bol-van/zapret2](https://github.com/bol-van/zapret2) | nfqws2, the zapret 2 engine |
| [Flowseal/zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube) | zapret 1 and 2 strategies |
| [dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy) | encrypted DNS proxy |
| [vpn-tethering-ultra](https://github.com/JagKubarev/vpn-tethering-ultra) | VPN tethering routing and BPF offload handling |
| [Flowseal/tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) | the original TG WS Proxy project |
| [tg-ws-proxy-rs](https://github.com/valnesfjord/tg-ws-proxy-rs) | TG WS Proxy in Rust |
| [libsu](https://github.com/topjohnwu/libsu) | root shell access in the app |
| [LiquidGlass](https://github.com/Abdullajon1881/LiquidGlass) | Liquid Glass rendering |
| [gh-proxy.com](https://gh-proxy.com/) | proxy used when GitHub is unreachable |
| [magisk-zapret2](https://git.zapret.moe/zapretdiscordyoutube/magisk-zapret2) | inspiration for this module |

## License

[GPL-3.0-only](LICENSE).