#!/system/bin/sh
MODDIR="${0%/*}/.."
. "$MODDIR/scripts/common.sh"

CONF="$MODDIR/config/zapret.conf"
FW="$MODDIR/scripts/firewall.sh"
TETHER="$MODDIR/scripts/tether.sh"
FETCH="$MODDIR/scripts/fetch.sh"
Z1_DIR="$MODDIR/zapret1"
Z2_DIR="$MODDIR/zapret2"
NFQWS1_PID="$RUN_DIR/nfqws.pid"
NFQWS2_PID="$RUN_DIR/nfqws2.pid"
UPDATE_DIR="$RUN_DIR/update"
UPDATE_JOB="$UPDATE_DIR/job"
APP_STATE="$RUN_DIR/app-update.state"
APP_PID="$RUN_DIR/app-update.pid"
UPDATE_PID="$RUN_DIR/update.pid"

EDITABLE="ENGINE STRATEGY YT_WS NFQWS_UID BACKEND IFACE TCP_PORTS QUIC_ENABLED GAME_FILTER_TCP GAME_FILTER_UDP BYPASS_PRIVATE BYPASS_VPN CONNTRACK_ACCT AUTO_START BACKUP_LISTS LOG_ENABLED SMART_MODE SMART_FAILS SMART_WINDOW UDP_PORTS APP_MODE APP_LIST AUTO_NETWORK AUTO_NETWORK_START AUTO_STOP_NONE WIFI_IFACE WIFI_ENGINE WIFI_STRATEGY MOBILE_IFACE MOBILE_ENGINE MOBILE_STRATEGY DOH_ENABLED DOH_AUTO_START DOH_PROVIDERS TG_AUTO_START TG_PORT TG_LAN TG_SECRET TG_DEFAULT_DOMAINS TG_TRANSPARENT TG_TRANSPARENT_IFACE TG_TRANSPARENT_PORT TG_SOCKS TG_SOCKS_PORT TG_CF_DOMAIN TG_CF_WORKER_DOMAIN TG_CF_BALANCE TG_CF_DISABLE_TLS TETHER_ENABLED TETHER_MODE TETHER_IFACES TETHER_VPN_IFACE TETHER_KILLSWITCH TETHER_NOPROV TETHER_OFFLOAD_OFF TETHER_TTL TETHER_QUIC_YT APP_QUIC_LIST"
NET_ROUTE="${ZAPRET_NET_ROUTE:-/proc/net/route}"
NET_SYS="${ZAPRET_NET_SYS:-/sys/class/net}"
AUTO_PID="$RUN_DIR/auto.pid"
AUTO_WANTED="$RUN_DIR/auto.wanted"
BC_STATE="$RUN_DIR/blockcheck.state"
BC_RESULTS="$RUN_DIR/blockcheck.results"
BC_PID="$RUN_DIR/blockcheck.pid"

die() {
    mlog ctl ERROR "$*"
    echo "error: $*" >&2
    exit 1
}

is_editable() {
    case " $EDITABLE " in *" $1 "*) return 0 ;; esac
    return 1
}

load_conf() {
    ENGINE="nfqws1"
    STRATEGY="general (ALT).bat"
    YT_WS="ws-disorder"
    QNUM=200
    FWMARK="0x40000000"
    NFQWS_UID="0:0"
    AUTO_START=0
    BACKUP_LISTS=0
    GAME_FILTER_TCP=0
    GAME_FILTER_UDP=0
    LOG_ENABLED=1
    SMART_MODE=0
    SMART_FAILS=3
    SMART_WINDOW=60
    AUTO_NETWORK=0
    AUTO_NETWORK_START=0
    AUTO_STOP_NONE=1
    WIFI_IFACE=wlan0
    WIFI_ENGINE=nfqws1
    WIFI_STRATEGY="general (ALT).bat"
    MOBILE_IFACE="rmnet_data+"
    MOBILE_ENGINE=nfqws1
    MOBILE_STRATEGY="general (ALT).bat"
    [ -f "$CONF" ] && . "$CONF"
    GF_TCP=""; GF_UDP=""
    [ "$GAME_FILTER_TCP" = 1 ] && GF_TCP="1024-65535"
    [ "$GAME_FILTER_UDP" = 1 ] && GF_UDP="1024-65535"
    if [ "$LOG_ENABLED" = 0 ]; then ENGINE_OUT=/dev/null; else ENGINE_OUT="$LOG"; fi
    [ -n "${ZAPRET_OVERRIDE_STRATEGY:-}" ] && STRATEGY="$ZAPRET_OVERRIDE_STRATEGY"
    [ -n "${ZAPRET_OVERRIDE_ENGINE:-}" ] && ENGINE="$ZAPRET_OVERRIDE_ENGINE"
    return 0
}

pid_alive() {
    [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null
}

engine_running() {
    pid_alive "$NFQWS1_PID" || pid_alive "$NFQWS2_PID" || pidof nfqws nfqws2 >/dev/null 2>&1
}

stop_engines() {
    for pf in "$NFQWS1_PID" "$NFQWS2_PID"; do
        if [ -f "$pf" ]; then
            kill "$(cat "$pf")" 2>/dev/null
            rm -f "$pf"
        fi
    done
    for p in $(pidof nfqws nfqws2 2>/dev/null); do
        kill "$p" 2>/dev/null
    done
    return 0
}

bat_args() {
    tr -d '\r' < "$1" | sed '/^[[:space:]]*$/d' \
        | sed -e ':a' -e '/\^[[:space:]]*$/N;s/\^[[:space:]]*\n/ /;ta' \
        | grep -i 'winws\.exe' | head -n 1 \
        | sed -e 's/.*winws\.exe"*//' \
              -e "s|%BIN%|$3/|g" \
              -e "s|%LISTS%|$2/|g" \
              -e "s|%GameFilterTCP%|$4|g" \
              -e "s|%GameFilterUDP%|$5|g" \
              -e 's/\^//g' -e 's/"//g' \
        | tr -s " $TAB" "\n" \
        | grep -v '^$' \
        | grep -v '^--wf-' \
        | sed -e 's/,,*/,/g' -e 's/,$//' -e 's/=,/=/' \
        | grep -v '=$'
}

yt_ws_strings() {
    YT_OPTS=""
    YT_PROFILE=""
    case "$YT_WS" in
        ws-fake)
            YT_ACTIONS="--lua-desync=fake:blob=gz:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=5 --lua-desync=multidisorder:pos=1,midsld:ip_id=zero"
            YT_EXTRA="--blob=gz:0x00000000" ;;
        ws-disorder)
            YT_ACTIONS="--lua-desync=multidisorder:pos=1,midsld-1:ip_id=zero"
            YT_EXTRA="" ;;
        ws-disorder2)
            YT_ACTIONS="--lua-desync=multidisorder:pos=1,sld+2,midsld+2,endhost-3:ip_id=zero"
            YT_EXTRA="" ;;
        *) return 0 ;;
    esac
    YT_OPTS="--wf-tcp-empty=1 --ipcache-hostname=1 --lua-init=@$Z2_LUA/wssize-compensate.lua --lua-init=@$Z2_LUA/wssize-retry.lua"
    [ -n "$YT_EXTRA" ] && YT_OPTS="$YT_OPTS $YT_EXTRA"
    YT_PROFILE="--name=GooglevideoWS --filter-tcp=443 --hostlist-domains=googlevideo.com --payload=all --in-range=-s1 --lua-desync=wssize_first_retry --lua-desync=wssize_compensate --in-range=x --lua-desync=wssize:wsize=1:scale=1 --payload=tls_client_hello $YT_ACTIONS --new"
    return 0
}

bat_tokens2() {
    yt_ws_strings
    tr -d '\r' < "$1" | sed '/^[[:space:]]*$/d' \
        | sed -e ':a' -e '/\^[[:space:]]*$/N;s/\^[[:space:]]*\n/ /;ta' \
        | grep -i 'winws2\?\.exe' | head -n 1 \
        | sed -e 's/.*winws2\?\.exe"*//' \
              -e "s|%BIN%|$3/|g" \
              -e "s|%LISTS%|$2/|g" \
              -e "s|%LUA%|$4/|g" \
              -e "s|%GameFilterTCP%|$5|g" \
              -e "s|%GameFilterUDP%|$6|g" \
              -e "s|%YoutubeWSOptions%|$YT_OPTS|g" \
              -e "s|%YoutubeWSProfile%|$YT_PROFILE|g" \
              -e 's/\^//g' \
        | awk '{
            out = ""; q = 0
            for (i = 1; i <= length($0); i++) {
                c = substr($0, i, 1)
                if (c == "\"") { q = !q; continue }
                if (!q && (c == " " || c == "\t")) {
                    if (out != "") { print out; out = "" }
                    continue
                }
                out = out c
            }
            if (out != "") print out
        }' \
        | sed -e 's/,,*/,/g' -e 's/,$//' -e 's/=,/=/' \
        | grep -v '=$'
}

bat_args2() {
    bat_tokens2 "$@" | grep -v '^--wf-'
}

b64() {
    if command -v base64 >/dev/null 2>&1; then
        base64 "$@"
    elif [ -n "$BB" ]; then
        "$BB" base64 "$@"
    else
        return 1
    fi
}

Z1_LISTS="$Z1_DIR/lists"
Z2_LISTS="$Z2_DIR/lists"
Z2_LUA="$Z2_DIR/lua"
ZAPRET2_MARK='winws2?\.exe|--lua-init|%LUA%|%YoutubeWS'
IPSET_FILE="$Z1_LISTS/ipset-all.txt"
IPSET_BACKUP="$IPSET_FILE.backup"
IPSET_CUSTOM="$IPSET_FILE.custom"
IPSET_URL="https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt"
UPLOAD_FILE="$RUN_DIR/upload.b64"
UPLOAD_MAX=262144

file_root() {
    case "$1" in
        lists1) FR_DIR="$Z1_LISTS"; FR_EXT=txt ;;
        lists2) FR_DIR="$Z2_LISTS"; FR_EXT=txt ;;
        strat1) FR_DIR="$Z1_DIR";   FR_EXT=bat ;;
        strat2) FR_DIR="$Z2_DIR";   FR_EXT=bat ;;
        *) die "unknown editor root: $1" ;;
    esac
}

file_name_ok() {
    case "$1" in
        ""|.*|*/*|*..*) die "invalid file name: $1" ;;
    esac
    case "$1" in *."$2") ;; *) die "file name must end in .$2" ;; esac
}

file_import_one() {
    src="$1"
    base="$2"
    file_name_ok "$base" "$FR_EXT"
    [ -f "$src" ] || die "no such file: $base"
    [ -L "$src" ] && die "symlinks cannot be imported"
    size=$(wc -c < "$src")
    [ "$size" -le "$UPLOAD_MAX" ] || die "$base is larger than 256 KB"
    [ "$size" -gt 0 ] || die "$base is empty"
    if [ "$root" = strat1 ] && ! tr -d '\r' < "$src" | grep -qi 'winws\.exe'; then
        die "$base is not a zapret 1 strategy: no winws.exe line"
    fi
    if [ "$root" = strat2 ] && ! tr -d '\r' < "$src" | grep -qiE "$ZAPRET2_MARK"; then
        die "$base is not a zapret 2 strategy: no winws2.exe, --lua-init or %LUA% line"
    fi
    stem="${base%.*}"
    name="$base"
    n=2
    while [ -e "$FR_DIR/$name" ]; do
        name="$stem ($n).$FR_EXT"
        n=$((n + 1))
    done
    mkdir -p "$FR_DIR" || die "cannot create $FR_DIR"
    cp "$src" "$FR_DIR/$name.new" && mv -f "$FR_DIR/$name.new" "$FR_DIR/$name" || die "could not write $name"
    mlog ctl INFO "imported $root/$name from $src"
    echo "imported $name"
}

import_archive() {
    src="$1"
    [ -f "$src" ] && [ ! -L "$src" ] || die "no such archive"
    listing=$(bbx tar -tvzf "$src" 2>/dev/null) || die "not a valid archive"
    [ -n "$listing" ] || die "the archive is empty"
    if printf '%s\n' "$listing" | grep -q '^[^-d]'; then
        die "the archive contains links or special files; refusing to import it"
    fi
    names="$RUN_DIR/import-names.txt"
    bbx tar -tzf "$src" 2>/dev/null | sed 's|^\./||' > "$names" || die "not a valid archive"
    tmpd="$RUN_DIR/import-archive"
    rm -rf "$tmpd"
    mkdir -p "$tmpd" || die "cannot create $tmpd"
    bbx tar -xzf "$src" -C "$tmpd" || { rm -rf "$tmpd"; die "extraction failed"; }
    count=0
    while IFS= read -r e; do
        case "$e" in
            ""|.*|*/*|*..*) rm -rf "$tmpd"; die "archive entry not allowed: $e" ;;
        esac
        file_import_one "$tmpd/$e" "$e"
        count=$((count + 1))
    done < "$names"
    rm -rf "$tmpd"
    echo "imported $count file(s)"
}

export_archive() {
    dest="$1"
    case "$dest" in
        /*) ;;
        *) die "destination must be a full path starting with /" ;;
    esac
    case "$dest" in *..*) die "destination may not contain .." ;; esac
    list="$RUN_DIR/export-names.txt"
    : > "$list"
    for f in "$FR_DIR"/*."$FR_EXT"; do [ -f "$f" ] && printf '%s\n' "${f##*/}" >> "$list"; done
    [ -s "$list" ] || die "nothing to export"
    tmp="$RUN_DIR/export.tar.gz"
    (cd "$FR_DIR" && bbx tar -czf "$tmp" -T "$list") || die "could not create the archive"
    mkdir -p "$(dirname "$dest")" && cp -f "$tmp" "$dest" && chmod 644 "$dest" || die "cannot write $dest"
    rm -f "$tmp"
    mlog ctl INFO "exported $root to $dest"
    echo "exported $(wc -l < "$list" | tr -d ' ') file(s)"
}

cmd_file() {
    sub="${1:-}"; root="${2:-}"
    file_root "$root"
    mkrun
    case "$sub" in
        list)
            [ -d "$FR_DIR" ] || return 0
            for f in "$FR_DIR"/*."$FR_EXT"; do [ -f "$f" ] && printf '%s\n' "${f##*/}"; done
            ;;
        read)
            name="${3:-}"; file_name_ok "$name" "$FR_EXT"
            path="$FR_DIR/$name"
            [ -f "$path" ] || die "no such file: $name"
            size=$(wc -c < "$path")
            [ "$size" -le "$UPLOAD_MAX" ] || die "$name is $size bytes; the editor handles files up to 256 KB"
            b64 "$path" | tr -d '\n'
            ;;
        write-begin)
            name="${3:-}"; file_name_ok "$name" "$FR_EXT"
            : > "$UPLOAD_FILE"
            echo "$name" > "$RUN_DIR/upload.name"
            ;;
        write-chunk)
            chunk="${4:-}"
            case "$chunk" in ""|*[!A-Za-z0-9+/=]*) die "bad upload chunk" ;; esac
            [ -f "$RUN_DIR/upload.name" ] || die "no upload in progress"
            printf '%s' "$chunk" >> "$UPLOAD_FILE"
            ;;
        write-commit)
            name="${3:-}"; file_name_ok "$name" "$FR_EXT"
            [ "$(cat "$RUN_DIR/upload.name" 2>/dev/null)" = "$name" ] || die "upload does not match $name"
            tmp="$RUN_DIR/upload.bin"
            b64 -d "$UPLOAD_FILE" > "$tmp" 2>/dev/null || die "upload is not valid base64"
            size=$(wc -c < "$tmp")
            [ "$size" -le "$UPLOAD_MAX" ] || die "file is larger than 256 KB"
            path="$FR_DIR/$name"
            if [ -f "$path" ] && [ "$(conf_get BACKUP_LISTS)" = 1 ]; then
                cp -f "$path" "$path.bak-$(date +%Y%m%d-%H%M%S)" 2>/dev/null
                mlog ctl INFO "backup kept before saving $name"
            fi
            cp -f "$tmp" "$path.new" && mv -f "$path.new" "$path" || die "could not write $name"
            rm -f "$UPLOAD_FILE" "$RUN_DIR/upload.name" "$tmp"
            mlog ctl INFO "saved $root/$name ($size bytes)"
            echo "saved $name"
            ;;
        create)
            name="${3:-}"; file_name_ok "$name" "$FR_EXT"
            [ -e "$FR_DIR/$name" ] && die "$name already exists"
            mkdir -p "$FR_DIR" || die "cannot create $FR_DIR"
            if [ "$root" = strat1 ]; then
                printf '%s\n' '@echo off' 'cd /d "%~dp0"' 'set "BIN=%~dp0bin\"' 'set "LISTS=%~dp0lists\"' > "$FR_DIR/$name"
                printf '%s\n' 'start "zapret" /min "%BIN%winws.exe" --filter-tcp=80,443 --dpi-desync=fake --dpi-desync-repeats=6' >> "$FR_DIR/$name"
            elif [ "$root" = strat2 ]; then
                printf '%s\n' '@echo off' 'cd /d "%~dp0"' 'set "BIN=%~dp0bin\"' 'set "LISTS=%~dp0lists\"' 'set "LUA=%~dp0lua\"' > "$FR_DIR/$name"
                printf '%s\n' 'start "zapret" /min "%BIN%winws2.exe" --wf-tcp-out=80,443 --lua-init=@"%LUA%blobs.lua" --lua-init=@"%LUA%zapret-lib.lua" --lua-init=@"%LUA%zapret-antidpi.lua" --name="TLS" --filter-tcp=80,443 --hostlist="%LISTS%list-general.txt" --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_ts=-600000:repeats=6 --lua-desync=fakedsplit:tcp_ts=-600000:repeats=6' >> "$FR_DIR/$name"
            else
                : > "$FR_DIR/$name"
            fi
            mlog ctl INFO "created $root/$name"
            echo "created $name"
            ;;
        delete)
            name="${3:-}"; file_name_ok "$name" "$FR_EXT"
            [ -f "$FR_DIR/$name" ] || die "no such file: $name"
            rm -f "$FR_DIR/$name" || die "could not delete $name"
            mlog ctl WARN "deleted $root/$name"
            echo "deleted $name"
            ;;
        copy)
            name="${3:-}"; new="${4:-}"
            file_name_ok "$name" "$FR_EXT"; file_name_ok "$new" "$FR_EXT"
            [ -f "$FR_DIR/$name" ] || die "no such file: $name"
            [ -e "$FR_DIR/$new" ] && die "$new already exists"
            cp "$FR_DIR/$name" "$FR_DIR/$new" || die "could not copy"
            mlog ctl INFO "copied $root/$name to $new"
            echo "copied to $new"
            ;;
        import)
            src="${3:-}"
            case "$src" in
                /*) ;;
                *) die "give the full path, starting with /" ;;
            esac
            file_import_one "$src" "$(basename "${4:-$src}")"
            ;;
        import-archive)
            src="${3:-}"
            case "$src" in
                /*) ;;
                *) die "give the full path, starting with /" ;;
            esac
            import_archive "$src"
            ;;
        export-archive)
            export_archive "${3:-}"
            ;;
        *) die "file subcommand: list|read|write-begin|write-chunk|write-commit|create|delete|copy|import|import-archive|export-archive" ;;
    esac
}

ipset_current() {
    [ -f "$IPSET_FILE" ] || { echo unknown; return; }
    size=$(wc -c < "$IPSET_FILE")
    if [ "$size" = 0 ]; then echo any; return; fi
    lines=$(grep -c . "$IPSET_FILE")
    if [ "$lines" = 1 ] && grep -q '^203\.0\.113\.113/32' "$IPSET_FILE"; then echo none; return; fi
    if [ -f "$IPSET_BACKUP" ] && cmp -s "$IPSET_FILE" "$IPSET_BACKUP"; then echo loaded; return; fi
    echo custom
}

ipset_fetch() {
    if command -v curl >/dev/null 2>&1; then
        capath=""
        [ -d /system/etc/security/cacerts ] && capath="--capath /system/etc/security/cacerts"
        curl -fsSL --connect-timeout 6 --max-time 30 $capath -o "$2" "$1"
    elif [ -x "$BB" ]; then
        "$BB" wget -q -T 15 -O "$2" "$1"
    else
        return 99
    fi
}

ipset_update() {
    [ -d "$Z1_LISTS" ] || [ -d "$Z2_LISTS" ] || die "Flowseal lists are not installed; run Update first"
    mkrun
    tmp="$RUN_DIR/ipset-service.tmp"
    got=""
    for url in $(app_candidates "$IPSET_URL"); do
        if ipset_fetch "$url" "$tmp" && [ -s "$tmp" ]; then got=1; break; fi
    done
    if [ -z "$got" ]; then rm -f "$tmp"; die "download failed on all mirrors"; fi
    if ! grep -q '[^[:space:]]' "$tmp"; then rm -f "$tmp"; die "the downloaded IPSet list is empty"; fi
    if [ -d "$Z1_LISTS" ]; then
        if [ "$(ipset_current)" = custom ] && [ -f "$IPSET_FILE" ]; then
            cp -f "$IPSET_FILE" "$IPSET_CUSTOM"
        fi
        cp -f "$tmp" "$IPSET_FILE" && cp -f "$tmp" "$IPSET_BACKUP" || die "cannot write the zapret 1 IPSet list"
    fi
    if [ -d "$Z2_LISTS" ]; then
        cp -f "$tmp" "$Z2_LISTS/ipset-all.txt" || die "cannot write the zapret 2 IPSet list"
    fi
    rm -f "$tmp"
    mlog ctl INFO "ipset lists updated from the repository"
    echo "IPSet lists updated from the repository (zapret 1 mode: loaded)"
}

cmd_ipset() {
    case "${1:-}" in
        get) ipset_current ;;
        update) ipset_update ;;
        set)
            mode="${2:-}"
            [ -d "$Z1_LISTS" ] || die "zapret1 lists are not installed; run Update first"
            cur=$(ipset_current)
            if [ "$cur" = custom ] && [ "$mode" != custom ] && [ -f "$IPSET_FILE" ]; then
                cp -f "$IPSET_FILE" "$IPSET_CUSTOM"
            fi
            if [ ! -f "$IPSET_BACKUP" ] && [ -f "$IPSET_FILE" ] && [ "$cur" != none ] && [ "$cur" != any ]; then
                cp -f "$IPSET_FILE" "$IPSET_BACKUP"
            fi
            case "$mode" in
                none)   printf '%s\n' '203.0.113.113/32' > "$IPSET_FILE" ;;
                any)    : > "$IPSET_FILE" ;;
                loaded)
                    if [ -f "$IPSET_BACKUP" ]; then cp -f "$IPSET_BACKUP" "$IPSET_FILE"; else : > "$IPSET_FILE"; fi ;;
                custom)
                    if [ -f "$IPSET_CUSTOM" ]; then cp -f "$IPSET_CUSTOM" "$IPSET_FILE"; else die "no custom ipset saved yet; edit the list first"; fi ;;
                *) die "ipset mode must be none, any, loaded or custom" ;;
            esac
            mlog ctl INFO "ipset mode set to $mode"
            echo "ipset=$mode"
            ;;
        *) die "ipset subcommand: get | set MODE | update" ;;
    esac
}

ensure_active_fakes() {
    fdir="${1:-$Z1_DIR}/bin"
    [ -d "$fdir" ] || return 0
    for active in ACTIVE_DISCORD_UDP.bin ACTIVE_GAME_UDP.bin; do
        [ -f "$fdir/$active" ] && continue
        src="$fdir/quic_initial_www_google_com.bin"
        [ -f "$src" ] || src=$(for f in "$fdir"/*.bin; do [ -f "$f" ] && echo "$f" && break; done)
        [ -n "$src" ] && cp -f "$src" "$fdir/$active" && mlog engine INFO "created default $active in $fdir"
    done
    return 0
}

ensure_user_lists() {
    mkdir -p "$1" 2>/dev/null
    [ -s "$1/ipset-exclude-user.txt" ] || printf '%s\n' '203.0.113.113/32' > "$1/ipset-exclude-user.txt" 2>/dev/null
    [ -s "$1/list-general-user.txt" ] || printf '%s\n%s\n' '# Never leave this file empty' 'domain.example.abc' > "$1/list-general-user.txt" 2>/dev/null
    [ -s "$1/list-exclude-user.txt" ] || printf '%s\n' 'domain.example.abc' > "$1/list-exclude-user.txt" 2>/dev/null
    return 0
}

cmd_fakes() {
    case "${1:-}" in
        list)
            [ -d "$Z1_DIR/bin" ] || return 0
            for f in "$Z1_DIR/bin"/*.bin; do
                [ -f "$f" ] || continue
                n="${f##*/}"
                case "$n" in ACTIVE_*) continue ;; esac
                printf '%s\n' "$n"
            done
            ;;
        get)
            for pair in discord:ACTIVE_DISCORD_UDP.bin game:ACTIVE_GAME_UDP.bin; do
                label="${pair%%:*}"; active="${pair#*:}"
                src=""
                if [ -f "$Z1_DIR/bin/$active" ]; then
                    for f in "$Z1_DIR/bin"/*.bin; do
                        case "${f##*/}" in ACTIVE_*) continue ;; esac
                        if [ -f "$f" ] && cmp -s "$f" "$Z1_DIR/bin/$active"; then src="${f##*/}"; break; fi
                    done
                    [ -n "$src" ] || src="custom"
                fi
                echo "$label=$src"
            done
            ;;
        set)
            target="${2:-}"; name="${3:-}"
            case "$target" in
                discord) active=ACTIVE_DISCORD_UDP.bin ;;
                game)    active=ACTIVE_GAME_UDP.bin ;;
                *) die "fake target must be discord or game" ;;
            esac
            case "$name" in ""|.*|*/*|*..*|ACTIVE_*) die "invalid fake name" ;; esac
            [ -f "$Z1_DIR/bin/$name" ] || die "no such fake: $name"
            cp -f "$Z1_DIR/bin/$name" "$Z1_DIR/bin/$active" || die "could not replace the active fake"
            if [ -d "$Z2_DIR/bin" ]; then
                z2src="$Z2_DIR/bin/$name"
                [ -f "$z2src" ] || z2src="$Z1_DIR/bin/$name"
                cp -f "$z2src" "$Z2_DIR/bin/$active" 2>/dev/null
            fi
            mlog ctl INFO "active $target fake set to $name"
            echo "$target=$name"
            ;;
        *) die "fakes subcommand: list | get | set discord|game NAME" ;;
    esac
}

TAB="$(printf '\t')"
bat_ports() {
    tr -d '\r' < "$1" | sed '/^[[:space:]]*$/d' \
        | sed -e ':a' -e '/\^[[:space:]]*$/N;s/\^[[:space:]]*\n/ /;ta' \
        | grep -i 'winws\.exe' | head -n 1 | tr -s " $TAB" '\n' \
        | grep -E "^--wf-$2=[0-9,%A-Za-z-]+" | sed 's/^[^=]*=//' | sed 's/%[A-Za-z]*%//g' \
        | tr ',' '\n' | grep -E '^[0-9-]+$' | sort -u | tr '\n' ',' | sed 's/,$//'
}

bat_ports2() {
    bat_tokens2 "$1" "$Z2_LISTS" "$Z2_DIR/bin" "$Z2_LUA" "$GF_TCP" "$GF_UDP" \
        | grep -E "^--wf-$2(-in|-out)?=[0-9,-]+\$" | sed 's/^[^=]*=//' \
        | tr ',' '\n' | grep -E '^[0-9-]+$' | sort -u | tr '\n' ',' | sed 's/,$//'
}

start_nfqws1() {
    BIN="$MODDIR/bin/nfqws"
    [ -x "$BIN" ] || { mlog engine ERROR "nfqws1 is not installed; run Update components"; return 1; }
    bat="$Z1_DIR/$STRATEGY"
    [ -f "$bat" ] || { mlog engine ERROR "strategy not found: $STRATEGY; run Update components"; return 1; }

    ensure_user_lists "$Z1_DIR/lists"

    ensure_active_fakes
    set -- --qnum="$QNUM" --dpi-desync-fwmark="$FWMARK" --uid="$NFQWS_UID"
    n_opts=0
    argfile="$RUN_DIR/nfqws1.args"
    mkrun
    bat_args "$bat" "$Z1_DIR/lists" "$Z1_DIR/bin" "$GF_TCP" "$GF_UDP" > "$argfile"
    if [ "$SMART_MODE" = 1 ]; then
        smart_ensure || { mlog engine ERROR "cannot prepare list-general-user-smart.txt"; return 1; }
        awk -v fails="${SMART_FAILS:-3}" -v window="${SMART_WINDOW:-60}" '
            /^--hostlist=.*\/list-general-user\.txt$/ {
                sub(/list-general-user\.txt$/, "list-general-user-smart.txt")
                if (!auto_done) {
                    sub(/^--hostlist=/, "--hostlist-auto=")
                    print
                    print "--hostlist-auto-fail-threshold=" fails
                    print "--hostlist-auto-fail-time=" window
                    print "--hostlist-auto-retrans-threshold=3"
                    auto_done = 1
                } else {
                    print
                }
                next
            }
            { print }
        ' "$argfile" > "$argfile.tmp" && mv -f "$argfile.tmp" "$argfile" || { mlog engine ERROR "cannot apply Smart Mode list"; return 1; }
        if grep -q '^--hostlist-auto=' "$argfile"; then
            mlog engine INFO "Smart Mode: detected domains are added to list-general-user-smart.txt"
        else
            mlog engine WARN "Smart Mode: strategy has no general hostlist, so detection is off"
        fi
    fi
    while IFS= read -r a; do
        [ -n "$a" ] || continue
        set -- "$@" "$a"
        n_opts=$((n_opts + 1))
    done < "$argfile"
    [ "$n_opts" -gt 0 ] || { mlog engine ERROR "no nfqws options could be read from $STRATEGY"; return 1; }
    mlog engine INFO "$STRATEGY compiled to $n_opts options"

    cd "$Z1_DIR" 2>/dev/null
    "$BIN" "$@" >>"$ENGINE_OUT" 2>&1 &
    echo $! > "$NFQWS1_PID"
    sleep 0.3
    if ! pid_alive "$NFQWS1_PID"; then
        rm -f "$NFQWS1_PID"
        mlog engine ERROR "nfqws1 exited immediately; see the lines above"
        return 1
    fi
    mlog engine INFO "nfqws1 running (pid $(cat "$NFQWS1_PID"), strategy $STRATEGY)"
}

start_nfqws2() {
    BIN="$MODDIR/bin/nfqws2"
    [ -x "$BIN" ] || { mlog engine ERROR "nfqws2 is not installed; run Update components"; return 1; }
    bat="$Z2_DIR/$STRATEGY"
    [ -f "$bat" ] && [ ! -L "$bat" ] || { mlog engine ERROR "strategy not found: $STRATEGY; run Update components"; return 1; }

    ensure_active_fakes "$Z2_DIR"
    ensure_user_lists "$Z2_LISTS"
    set -- --qnum="$QNUM" --fwmark="$FWMARK" --uid="$NFQWS_UID"
    n_opts=0
    argfile="$RUN_DIR/nfqws2.args"
    mkrun
    bat_args2 "$bat" "$Z2_LISTS" "$Z2_DIR/bin" "$Z2_LUA" "$GF_TCP" "$GF_UDP" > "$argfile"
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        set -- "$@" "$line"
        n_opts=$((n_opts + 1))
    done < "$argfile"
    if [ "$n_opts" -eq 0 ]; then
        mlog engine ERROR "no options could be read from $STRATEGY"
        return 1
    fi
    mlog engine INFO "$STRATEGY compiled to $n_opts options (YouTube WS: $YT_WS)"

    cd "$Z2_DIR" || { mlog engine ERROR "zapret2 directory missing"; return 1; }
    EXEDIR="$Z2_DIR"
    export EXEDIR
    mkrun
    if ! "$BIN" --dry-run "$@" >"$RUN_DIR/dryrun.log" 2>&1; then
        mlog engine ERROR "nfqws2 rejected strategy $STRATEGY (dry-run):"
        tail -n 20 "$RUN_DIR/dryrun.log" >> "$ENGINE_OUT"
        echo "nfqws2 rejected strategy $STRATEGY: $(tail -n 1 "$RUN_DIR/dryrun.log")"
        return 1
    fi
    mlog engine INFO "nfqws2 dry-run accepted the strategy"

    rm -f "$NFQWS2_PID"
    "$BIN" --daemon --pidfile="$NFQWS2_PID" "$@" >>"$ENGINE_OUT" 2>&1
    n=0
    while [ "$n" -lt 100 ]; do
        if pid_alive "$NFQWS2_PID"; then
            mlog engine INFO "nfqws2 running (pid $(cat "$NFQWS2_PID"), strategy $STRATEGY)"
            return 0
        fi
        n=$((n + 1))
        sleep 0.1
    done
    mlog engine ERROR "nfqws2 did not write a live pidfile within 10 s"
    return 1
}

wifi_up() {
    [ "$(cat "$NET_SYS/$WIFI_IFACE/operstate" 2>/dev/null)" = up ] && [ "$(cat "$NET_SYS/$WIFI_IFACE/carrier" 2>/dev/null)" = 1 ]
}

net_profile() {
    if wifi_up; then
        echo wifi
        return 0
    fi
    pat=$(echo "$MOBILE_IFACE" | tr '+' '*')
    for ifc in $(awk 'NR>1 {print $1}' "$NET_ROUTE" 2>/dev/null); do
        case "$ifc" in
            $pat)
                st=$(cat "$NET_SYS/$ifc/operstate" 2>/dev/null)
                if [ "$st" = up ] || [ "$st" = unknown ]; then
                    echo mobile
                    return 0
                fi
                ;;
        esac
    done
    echo none
}

halt_all() {
    stop_engines
    sh "$FW" stop >/dev/null 2>&1
    rm -f "$RUN_DIR/active.engine" "$RUN_DIR/active.strategy"
}

set_wanted() {
    mkrun
    echo "$1" > "$AUTO_WANTED"
}

ensure_auto_loop() {
    if [ -f "$AUTO_PID" ] && kill -0 "$(cat "$AUTO_PID")" 2>/dev/null; then
        return 0
    fi
    if command -v setsid >/dev/null 2>&1; then
        MLOG_ECHO=0 setsid sh "$MODDIR/scripts/zapret-ctl.sh" auto-loop </dev/null >/dev/null 2>&1 &
    else
        MLOG_ECHO=0 sh "$MODDIR/scripts/zapret-ctl.sh" auto-loop </dev/null >/dev/null 2>&1 &
    fi
    mlog ctl INFO "auto profile watcher started"
}

stop_auto_loop() {
    if [ -f "$AUTO_PID" ]; then
        kill "$(cat "$AUTO_PID")" 2>/dev/null
        rm -f "$AUTO_PID"
        mlog ctl INFO "auto profile watcher stopped"
    fi
}

cmd_auto_loop() {
    trap '' HUP
    mkrun
    echo $$ > "$AUTO_PID"
    applied="$(cat "$RUN_DIR/auto.applied" 2>/dev/null)"
    stable=""
    count=0
    while :; do
        load_conf
        [ "$AUTO_NETWORK" = 1 ] || break
        date +%s > "$RUN_DIR/auto.heartbeat"
        if ! bc_busy && [ "$(cat "$AUTO_WANTED" 2>/dev/null)" = 1 ]; then
            p=$(net_profile)
            if [ "$p" = "$stable" ]; then
                count=$((count + 1))
            else
                stable="$p"
                count=1
            fi
            if [ "$count" -ge 2 ] && [ "$p" != "$applied" ]; then
                applied="$p"
                echo "$p" > "$RUN_DIR/auto.applied"
                if [ "$p" = none ]; then
                    mlog ctl INFO "no Wi-Fi or mobile connection"
                    if [ "$AUTO_STOP_NONE" = 1 ]; then
                        halt_all
                        mlog ctl INFO "engine stopped; it starts again when a connection comes up"
                    fi
                else
                    profile_map "$p"
                    mlog ctl INFO "network changed to $p: switching to $PE · $PS"
                    sh "$MODDIR/scripts/zapret-ctl.sh" restart >>"$LOG" 2>&1
                fi
            fi
        fi
        sleep "${AUTO_INTERVAL:-10}"
    done
    rm -f "$AUTO_PID"
}

cmd_auto_ensure() {
    load_conf
    if [ "$AUTO_NETWORK" = 1 ]; then ensure_auto_loop; fi
    return 0
}

profile_map() {
    case "$1" in
        wifi)   PE="$WIFI_ENGINE";   PS="$WIFI_STRATEGY" ;;
        mobile) PE="$MOBILE_ENGINE"; PS="$MOBILE_STRATEGY" ;;
        *)      PE="";               PS="" ;;
    esac
}

engine_for_strategy() {
    case "$1" in
        *.bat) echo nfqws1 ;;
        *.txt) echo nfqws2 ;;
        *)     echo "" ;;
    esac
}

cmd_start() {
    load_conf
    profile=0
    if [ "$AUTO_NETWORK" = 1 ] && [ -z "${ZAPRET_IGNORE_PROFILE:-}" ]; then
        profile=1
        prof=$(net_profile)
        profile_map "$prof"
        mkrun
        echo "$prof" > "$RUN_DIR/auto.applied"
        ensure_auto_loop
        if [ -z "$PE" ]; then
            set_wanted 1
            mlog ctl ERROR "auto profile: no Wi-Fi or mobile connection is up; the engine starts when one comes up"
            return 1
        fi
        ENGINE="$PE"
        STRATEGY="$PS"
        mlog ctl INFO "auto profile: $prof"
    fi
    want=$(engine_for_strategy "$STRATEGY")
    if [ -n "$want" ] && [ "$want" != "$ENGINE" ]; then
        mlog ctl WARN "$STRATEGY is a $want strategy; starting it on $want instead of $ENGINE"
        ENGINE="$want"
    fi
    if [ "$profile" = 1 ]; then set_wanted 1; else set_wanted 0; fi
    mlog ctl INFO "start requested (engine=$ENGINE, preset=$STRATEGY)"
    rm -f "$RUN_DIR/active.engine" "$RUN_DIR/active.strategy"
    stop_engines
    ZAPRET_EXTRA_TCP=""
    ZAPRET_EXTRA_UDP=""
    case "$ENGINE" in
        nfqws2)
            if [ -f "$Z2_DIR/$STRATEGY" ]; then
                ZAPRET_EXTRA_TCP=$(bat_ports2 "$Z2_DIR/$STRATEGY" tcp)
                ZAPRET_EXTRA_UDP=$(bat_ports2 "$Z2_DIR/$STRATEGY" udp)
            fi ;;
        nfqws1)
            if [ -f "$Z1_DIR/$STRATEGY" ]; then
                ZAPRET_EXTRA_TCP=$(bat_ports "$Z1_DIR/$STRATEGY" tcp)
                ZAPRET_EXTRA_UDP=$(bat_ports "$Z1_DIR/$STRATEGY" udp)
            fi
            [ -n "$GF_TCP" ] && ZAPRET_EXTRA_TCP="${ZAPRET_EXTRA_TCP:+$ZAPRET_EXTRA_TCP,}$GF_TCP"
            [ -n "$GF_UDP" ] && ZAPRET_EXTRA_UDP="${ZAPRET_EXTRA_UDP:+$ZAPRET_EXTRA_UDP,}$GF_UDP" ;;
    esac
    export ZAPRET_EXTRA_TCP ZAPRET_EXTRA_UDP
    mlog ctl INFO "firewall ports from the strategy: tcp=${ZAPRET_EXTRA_TCP:-none} udp=${ZAPRET_EXTRA_UDP:-none}"
    if ! sh "$FW" start; then
        mlog ctl ERROR "firewall did not start"
        return 1
    fi
    case "$ENGINE" in
        nfqws1) start_nfqws1 ;;
        nfqws2) start_nfqws2 ;;
        *) mlog ctl ERROR "unknown ENGINE '$ENGINE'"; false ;;
    esac || {
        mlog ctl ERROR "engine failed; rolling the firewall back so traffic is not queued"
        sh "$FW" stop >/dev/null 2>&1
        return 1
    }
    mkrun
    echo "$ENGINE" > "$RUN_DIR/active.engine"
    echo "$STRATEGY" > "$RUN_DIR/active.strategy"
    mlog ctl INFO "start complete"
    ensure_safety
}

cmd_stop() {
    set_wanted 0
    mlog ctl INFO "stop requested"
    halt_all
    mlog ctl INFO "stopped"
}

private_dns_cached() {
    cache="$RUN_DIR/private-dns.cache"
    now=$(date +%s)
    if [ -f "$cache" ] && [ $(( now - $(sed -n 1p "$cache") )) -lt 30 ]; then
        sed -n 2,3p "$cache"
        return 0
    fi
    mode=$(settings get global private_dns_mode 2>/dev/null)
    host=$(settings get global private_dns_specifier 2>/dev/null)
    mkrun
    printf '%s\nmode=%s\nhost=%s\n' "$now" "$mode" "$host" > "$cache"
    printf 'mode=%s\nhost=%s\n' "$mode" "$host"
}

cmd_status() {
    load_conf
    echo "module_version=$(sed -n 's/^version=//p' "$MODDIR/module.prop")"
    echo "engine=$ENGINE"
    echo "strategy=$STRATEGY"
    echo "active_engine=$(cat "$RUN_DIR/active.engine" 2>/dev/null)"
    echo "active_strategy=$(cat "$RUN_DIR/active.strategy" 2>/dev/null)"
    if [ "$AUTO_NETWORK" = 1 ]; then
        prof=$(net_profile)
        profile_map "$prof"
        hb=$(cat "$RUN_DIR/auto.heartbeat" 2>/dev/null)
        if [ -n "$hb" ] && [ $(( $(date +%s) - hb )) -lt 40 ]; then echo "auto_watcher=alive"; else echo "auto_watcher=dead"; fi
        echo "auto_profile=$prof"
        echo "auto_engine=$PE"
        echo "auto_strategy=$PS"
        echo "auto_wanted=$(cat "$AUTO_WANTED" 2>/dev/null || echo 0)"
    fi
    sh "$FW" status 2>/dev/null
    if engine_running; then echo "nfqws_running=1"; else echo "nfqws_running=0"; fi
    for c in nfqws1 nfqws2 dnscrypt tgws; do
        [ -f "$RUN_DIR/$c.version" ] && echo "${c}_version=$(cat "$RUN_DIR/$c.version")"
    done
    dns=$(private_dns_cached)
    printf '%s\n' "$dns" | sed -n -e 's/^mode=/dns_mode=/p' -e 's/^host=/dns_host=/p'
    echo "doh_running=$(doh_running && echo 1 || echo 0)"
    echo "doh_count=$(doh_normalize "$(conf_get DOH_PROVIDERS)" | wc -w | tr -d ' ')"
    echo "strategies_count=$(count_files "$Z1_DIR" '*.bat')"
    return 0
}

cmd_dump() {
    src="$CONF"
    [ -f "$src" ] || src=/dev/null
    awk -v keys="$EDITABLE" '
        BEGIN { n = split(keys, order, " "); for (i = 1; i <= n; i++) want[order[i]] = 1 }
        {
            e = index($0, "=")
            if (e > 1 && substr($0, 1, e - 1) in want) val[substr($0, 1, e - 1)] = substr($0, e + 1)
        }
        END {
            for (i = 1; i <= n; i++) {
                v = val[order[i]]
                sub(/^"/, "", v)
                sub(/"$/, "", v)
                print order[i] "=" v
            }
        }' "$src" | while IFS= read -r line; do echo "$line"; done
}

cmd_set() {
    k="$1"
    v="$2"
    is_editable "$k" || die "setting not editable: $k"
    case "$k" in
        ENGINE)
            case "$v" in nfqws1|nfqws2) ;; *) die "ENGINE must be nfqws1 or nfqws2" ;; esac ;;
        STRATEGY)
            case "$v" in ""|*/*|*..*) die "invalid strategy name" ;; esac
            load_conf
            d="$Z2_DIR"
            [ "$ENGINE" = nfqws1 ] && d="$Z1_DIR"
            [ -f "$d/$v" ] || die "strategy not installed: $v" ;;
        YT_WS)
            case "$v" in disabled|ws-fake|ws-disorder|ws-disorder2) ;; *) die "YT_WS must be disabled, ws-fake, ws-disorder or ws-disorder2" ;; esac ;;
        NFQWS_UID)
            case "$v" in ""|*[!0-9:]*) die "NFQWS_UID must look like 0:0" ;; esac ;;
        AUTO_NETWORK_START|AUTO_STOP_NONE)
            case "$v" in 0|1) ;; *) die "$k must be 0 or 1" ;; esac ;;
        UDP_PORTS)
            case "$v" in ""|*[!0-9,-]*) die "UDP_PORTS may only contain ports, ranges and commas" ;; esac ;;
        APP_MODE)
            case "$v" in disabled|include|exclude) ;; *) die "APP_MODE must be disabled, include or exclude" ;; esac ;;
        APP_LIST)
            case "$v" in *[!A-Za-z0-9._,]*) die "APP_LIST may only contain package names, UIDs and commas" ;; esac ;;
        DOH_ENABLED|DOH_AUTO_START)
            case "$v" in 0|1) ;; *) die "$k must be 0 or 1" ;; esac ;;
        DOH_PROVIDERS)
            case "$v" in *[!A-Za-z0-9,._-]*) die "DOH_PROVIDERS may only contain provider ids and commas" ;; esac ;;
        TG_AUTO_START|TG_LAN|TG_DEFAULT_DOMAINS)
            case "$v" in 0|1) ;; *) die "$k must be 0 or 1" ;; esac ;;
        TG_PORT)
            case "$v" in ""|*[!0-9]*) die "TG_PORT must be a number" ;; esac
            [ "$v" -ge 1 ] && [ "$v" -le 65535 ] || die "TG_PORT must be 1-65535" ;;
        TETHER_ENABLED|TETHER_KILLSWITCH|TETHER_NOPROV|TETHER_OFFLOAD_OFF|TETHER_QUIC_YT)
            case "$v" in 0|1) ;; *) die "$k must be 0 or 1" ;; esac ;;
        TETHER_MODE)
            case "$v" in direct|vpn) ;; *) die "TETHER_MODE must be direct or vpn" ;; esac ;;
        TETHER_TTL)
            case "$v" in ""|*[!0-9]*) die "TETHER_TTL must be a number from 0 to 255 (0 = off)" ;; esac
            [ "$v" -le 255 ] || die "TETHER_TTL must be a number from 0 to 255 (0 = off)" ;;
        TETHER_IFACES)
            case "$v" in ""|*[!A-Za-z0-9,._+-]*) die "TETHER_IFACES must be comma-separated interface names" ;; esac ;;
        TETHER_VPN_IFACE)
            case "$v" in ""|*[!A-Za-z0-9._+*-]*) die "invalid VPN interface name" ;; esac ;;
        APP_QUIC_LIST)
            case "$v" in *[!A-Za-z0-9._,]*) die "APP_QUIC_LIST may only contain package names, UIDs and commas" ;; esac ;;
        TG_TRANSPARENT|TG_SOCKS|TG_CF_BALANCE|TG_CF_DISABLE_TLS)
            case "$v" in 0|1) ;; *) die "$k must be 0 or 1" ;; esac ;;
        TG_TRANSPARENT_IFACE)
            case "$v" in ""|*[!A-Za-z0-9._+,-]*) die "TG_TRANSPARENT_IFACE must be comma-separated interface names" ;; esac ;;
        TG_TRANSPARENT_PORT)
            case "$v" in ""|*[!0-9]*) [ -z "$v" ] || die "TG_TRANSPARENT_PORT must be a port number or empty" ;; esac
            if [ -n "$v" ]; then [ "$v" -ge 1 ] && [ "$v" -le 65535 ] || die "TG_TRANSPARENT_PORT must be 1-65535"; fi ;;
        TG_SOCKS_PORT)
            case "$v" in ""|*[!0-9]*) die "TG_SOCKS_PORT must be a number" ;; esac
            [ "$v" -ge 1 ] && [ "$v" -le 65535 ] || die "TG_SOCKS_PORT must be 1-65535" ;;
        TG_CF_DOMAIN|TG_CF_WORKER_DOMAIN)
            case "$v" in *[!A-Za-z0-9.,-]*) die "$k may only contain domain names and commas" ;; esac ;;
        TG_SECRET)
            case "$v" in *[!0-9a-fA-F]*) die "TG_SECRET must be 32 hex characters" ;; esac
            [ "${#v}" -eq 32 ] || die "TG_SECRET must be 32 hex characters" ;;
        SMART_FAILS)
            case "$v" in ""|*[!0-9]*) die "SMART_FAILS must be a number from 1 to 20" ;; esac
            [ "$v" -ge 1 ] && [ "$v" -le 20 ] || die "SMART_FAILS must be a number from 1 to 20" ;;
        SMART_WINDOW)
            case "$v" in ""|*[!0-9]*) die "SMART_WINDOW must be a number of seconds from 1 to 3600" ;; esac
            [ "$v" -ge 1 ] && [ "$v" -le 3600 ] || die "SMART_WINDOW must be a number of seconds from 1 to 3600" ;;
        SMART_MODE)
            case "$v" in 0|1) ;; *) die "SMART_MODE must be 0 or 1" ;; esac
            if [ "$v" = 1 ]; then smart_ensure || die "cannot create list-general-user-smart.txt"; fi ;;
        IFACE|WIFI_IFACE|MOBILE_IFACE)
            case "$v" in ""|*[!A-Za-z0-9._+-]*) die "invalid interface name" ;; esac ;;
        AUTO_NETWORK)
            case "$v" in 0|1) ;; *) die "AUTO_NETWORK must be 0 or 1" ;; esac ;;
        WIFI_ENGINE|MOBILE_ENGINE)
            case "$v" in nfqws1|nfqws2) ;; *) die "$k must be nfqws1 or nfqws2" ;; esac ;;
        WIFI_STRATEGY|MOBILE_STRATEGY)
            case "$v" in ""|*/*|*..*) die "invalid strategy name" ;; esac
            if [ "$k" = WIFI_STRATEGY ]; then eng_key=WIFI_ENGINE; else eng_key=MOBILE_ENGINE; fi
            eng=$(conf_get "$eng_key")
            d="$Z2_DIR"
            [ "$eng" = nfqws1 ] && d="$Z1_DIR"
            [ -f "$d/$v" ] || die "strategy not installed for ${eng:-nfqws2}: $v" ;;
        *)
            case "$v" in *[!A-Za-z0-9,._-]*) die "invalid value for $k" ;; esac ;;
    esac
    [ -f "$CONF" ] || die "config missing: $CONF"
    if grep -q "^$k=" "$CONF"; then
        sed -i "s|^$k=.*|$k=\"$v\"|" "$CONF" || die "could not write $CONF"
    else
        echo "$k=\"$v\"" >> "$CONF" || die "could not write $CONF"
    fi
    mlog ctl INFO "setting changed: $k=$v"
    echo "ok $k=$v"
    if [ "$k" = AUTO_NETWORK ]; then
        if [ "$v" = 1 ]; then
            if engine_running; then set_wanted 1; else set_wanted 0; fi
            ensure_auto_loop
        else
            set_wanted 0
            stop_auto_loop
        fi
    fi
}

cmd_strategies() {
    load_conf
    case "${1:-}" in nfqws1|nfqws2) ENGINE="$1" ;; esac
    if [ "$ENGINE" = nfqws1 ]; then
        for f in "$Z1_DIR"/*.bat; do [ -f "$f" ] && printf '%s\n' "${f##*/}"; done
    else
        for f in "$Z2_DIR"/*.bat; do [ -f "$f" ] && printf '%s\n' "${f##*/}"; done
    fi
    return 0
}

count_files() {
    n=0
    for f in "$1"/$2; do [ -f "$f" ] && n=$((n + 1)); done
    echo "$n"
}

update_busy() {
    [ -f "$UPDATE_PID" ] && kill -0 "$(cat "$UPDATE_PID")" 2>/dev/null
}

cmd_update() {
    tgt="${1:-}"
    case "$tgt" in
        nfqws1|nfqws2|strategies|dnscrypt|tgws|all) ;;
        *) die "update target must be nfqws1, nfqws2, strategies, dnscrypt, tgws or all" ;;
    esac
    if update_busy; then
        echo "an update is already running; wait for it to finish"
        mlog ctl WARN "update $tgt refused: another update is running"
        return 1
    fi
    mkrun
    rotate_log
    mlog ctl INFO "update $tgt requested"
    MLOG_ECHO=0 sh "$FETCH" "$tgt" >>"$LOG" 2>&1 </dev/null &
    echo $! > "$UPDATE_PID"
    echo "update $tgt started (pid $!)"
}

cmd_update_cancel() {
    if ! update_busy; then
        echo "no update is running"
        return 0
    fi
    pid="$(cat "$UPDATE_PID")"
    pkill -P "$pid" 2>/dev/null
    kill "$pid" 2>/dev/null
    rm -f "$UPDATE_PID"
    for f in "$UPDATE_DIR"/*.item; do
        [ -f "$f" ] || continue
        st=$(sed -n 's/^state=//p' "$f" | head -n 1)
        case "$st" in
            queued|running) printf 'state=cancelled\nmsg=cancelled by user\nupdated=%s\n' "$(date +%s)" > "$f" ;;
        esac
    done
    if [ -f "$UPDATE_JOB" ]; then
        sed 's/^state=running$/state=cancelled/' "$UPDATE_JOB" > "$UPDATE_JOB.tmp" && mv -f "$UPDATE_JOB.tmp" "$UPDATE_JOB"
    fi
    mlog ctl WARN "update cancelled by user"
    echo "update cancelled"
}

cmd_uninstall() {
    tgt="${1:-}"
    case "$tgt" in
        nfqws1|nfqws2|strategies|dnscrypt|tgws) ;;
        *) die "uninstall target must be nfqws1, nfqws2, strategies, dnscrypt or tgws" ;;
    esac
    if update_busy; then
        echo "an update is already running; wait for it to finish"
        return 1
    fi
    case "$tgt" in
        nfqws1|nfqws2|strategies)
            if engine_running; then echo "stop zapret before uninstalling $tgt"; return 1; fi ;;
        dnscrypt)
            if doh_running; then echo "stop the DoH proxy before uninstalling dnscrypt-proxy"; return 1; fi ;;
        tgws)
            if tg_running; then echo "stop the TG proxy before uninstalling tg-ws-proxy"; return 1; fi ;;
    esac
    case "$tgt" in
        nfqws1)    rm -f "$MODDIR/bin/nfqws" "$RUN_DIR/nfqws1.version" ;;
        nfqws2)    rm -f "$MODDIR/bin/nfqws2" "$RUN_DIR/nfqws2.version" ;;
        dnscrypt)  rm -f "$MODDIR/bin/dnscrypt-proxy" "$RUN_DIR/dnscrypt.version" ;;
        tgws)      rm -f "$MODDIR/bin/tg-ws-proxy" "$RUN_DIR/tgws.version" ;;
        strategies)
            rm -f "$Z1_DIR"/general*.bat "$Z2_DIR"/general*.bat
            rm -rf "$Z2_DIR/lua"
            rm -f "$RUN_DIR/strategies.version" "$RUN_DIR/strategies1.version"
            ;;
    esac
    mlog ctl INFO "uninstalled $tgt"
    echo "uninstalled $tgt"
}

cmd_update_status() {
    st=idle; tgt=""; cur=""; started=""
    if [ -f "$UPDATE_JOB" ]; then
        while IFS= read -r line; do
            case "$line" in
                state=*)   st="${line#state=}" ;;
                target=*)  tgt="${line#target=}" ;;
                current=*) cur="${line#current=}" ;;
                started=*) started="${line#started=}" ;;
            esac
        done < "$UPDATE_JOB"
    fi
    stale=0
    if [ "$st" = running ] && ! update_busy; then
        st=failed
        stale=1
        mlog ctl ERROR "update process stopped unexpectedly"
    fi
    now=$(date +%s)
    echo "update_state=$st"
    echo "update_target=$tgt"
    echo "update_current=$cur"
    echo "update_elapsed=$(( now - ${started:-$now} ))"
    for n in strategies nfqws1 nfqws2 dnscrypt tgws; do
        is=""; im=""
        if [ -f "$UPDATE_DIR/$n.item" ]; then
            is=$(sed -n 's/^state=//p' "$UPDATE_DIR/$n.item" | head -n 1)
            im=$(sed -n 's/^msg=//p' "$UPDATE_DIR/$n.item" | head -n 1)
        fi
        if [ "$stale" = 1 ] && { [ "$is" = running ] || [ "$is" = queued ]; }; then
            is=failed
            im="update process stopped"
        fi
        echo "item_$n=$is"
        echo "item_${n}_msg=$im"
    done
}

bc_busy() {
    [ -f "$BC_PID" ] && kill -0 "$(cat "$BC_PID")" 2>/dev/null
}

cmd_blockcheck() {
    case "${1:-}" in
        start)
            if bc_busy; then
                echo "Blockcheck is already running"
                return 1
            fi
            n="${2:-15}"
            case "$n" in *[\;\$\`\"\'\\]*|*..*|*/*) die "preset selection contains characters that are not allowed" ;; esac
            eng_opt="${3:-}"
            case "$eng_opt" in ""|nfqws1|nfqws2) ;; *) die "engine must be nfqws1 or nfqws2" ;; esac
            svc_opt="${4:-}"
            case "$svc_opt" in *[!a-z0-9,]*) die "services must be keys from config/blockcheck-targets.txt, separated by commas" ;; esac
            mkrun
            rm -f "$BC_RESULTS" "$RUN_DIR/blockcheck.raw"
            was=0
            if sh "$FW" status 2>/dev/null | grep -q '^firewall_active=1'; then was=1; fi
            if [ "$was" = 1 ] || engine_running; then
                mlog ctl INFO "stopping the running engine before Blockcheck"
                stop_engines
                sh "$FW" stop >/dev/null 2>&1
            fi
            mlog ctl INFO "blockcheck requested (presets=$n, engine=${eng_opt:-config}, services=${svc_opt:-default})"
            {
                echo "engine=$(conf_get ENGINE)"
                echo "state=running"
                echo "step=starting"
                echo "done=0"
                echo "total=0"
                echo "message=starting Blockcheck"
                echo "was_active=$was"
                echo "dns="
                echo "started=$(date +%s)"
                echo "updated=$(date +%s)"
            } > "$BC_STATE"
            ZAPRET_IGNORE_PROFILE=1 ZAPRET_BC_RESTORE="$was" MLOG_ECHO=0 sh "$MODDIR/scripts/blockcheck.sh" run "$n" "$eng_opt" "$svc_opt" >/dev/null 2>&1 </dev/null &
            echo $! > "$BC_PID"
            echo "blockcheck started (pid $!)"
            ;;
        cancel)
            was=0
            [ -f "$BC_STATE" ] && was=$(sed -n 's/^was_active=//p' "$BC_STATE")
            if bc_busy; then
                pkill -P "$(cat "$BC_PID")" 2>/dev/null
                kill "$(cat "$BC_PID")" 2>/dev/null
            fi
            rm -f "$BC_PID"
            network_clean "blockcheck cancelled" >/dev/null 2>&1
            mkrun
            eng=$(sed -n 's/^engine=//p' "$BC_STATE" 2>/dev/null)
            dnsn=$(sed -n 's/^dns=//p' "$BC_STATE" 2>/dev/null)
            {
                echo "engine=$eng"
                echo "state=cancelled"
                echo "step="
                echo "done=0"
                echo "total=0"
                echo "message=cancelled by user"
                echo "was_active=$was"
                echo "dns=$dnsn"
                echo "started=$(date +%s)"
                echo "updated=$(date +%s)"
            } > "$BC_STATE"
            mlog ctl WARN "blockcheck cancelled"
            if [ "$was" = 1 ]; then
                mlog ctl INFO "restoring the firewall that was running before Blockcheck"
                cmd_start
            fi
            echo "blockcheck cancelled"
            ;;
        apply)
            best=$(grep -v '^__baseline' "$BC_RESULTS" 2>/dev/null | awk -F'|' '$9 == "" {print $1; exit}')
            [ -n "$best" ] || die "no Blockcheck result to apply; run Blockcheck first"
            eng=$(sed -n 's/^engine=//p' "$BC_STATE" 2>/dev/null)
            case "$eng" in nfqws1|nfqws2) ;; *) die "Blockcheck result has no engine recorded" ;; esac
            cmd_set ENGINE "$eng" >/dev/null
            cmd_set STRATEGY "$best" || die "could not apply $best"
            mlog ctl INFO "applied best Blockcheck result: $eng $best"
            ;;
        *)
            die "blockcheck subcommand must be start [N], cancel or apply"
            ;;
    esac
}

network_clean() {
    why="${1:-manual}"
    mlog ctl WARN "network clean ($why): removing module firewall rules and DNS redirect, stopping engines"
    stop_engines
    sh "$FW" stop >/dev/null 2>&1
    doh_drop_dns
    sh "$TETHER" remove-tether >/dev/null 2>&1
    if [ -f "$SAFETY_PID" ]; then kill "$(cat "$SAFETY_PID")" 2>/dev/null; fi
    rm -f "$SAFETY_PID" "$RUN_DIR/active.engine" "$RUN_DIR/active.strategy"
    left=$(network_leftovers)
    if [ -z "$left" ]; then
        mlog ctl INFO "network clean: nothing from the module is left"
    else
        mlog ctl ERROR "network clean: still present:$left"
    fi
    [ -z "$left" ]
}

network_leftovers() {
    l=""
    sh "$FW" status >/dev/null 2>&1 && l="$l firewall"
    nft list table ip "$DOH_NFT_TABLE" >/dev/null 2>&1 && l="$l dns-redirect(nft,v4)"
    nft list table ip6 "$DOH_NFT_TABLE" >/dev/null 2>&1 && l="$l dns-redirect(nft,v6)"
    for b in iptables-legacy iptables ip6tables; do
        command -v "$b" >/dev/null 2>&1 || continue
        $b -w 5 -t nat -S OUTPUT 2>/dev/null | grep -q "$DOH_IPT_CHAIN" && l="$l dns-redirect($b)"
    done
    doh_running && l="$l doh-proxy"
    engine_running && l="$l engine"
    echo "$l"
}

doh_drop_dns() {
    doh_stop_proc
    doh_rules_remove
    rm -f "$RUN_DIR/doh-ips.txt" "$RUN_DIR/private-dns.cache"
    doh_restore_private_dns
    cmd_set DOH_ENABLED 0 >/dev/null 2>&1
}

dns_probe() {
    command -v curl >/dev/null 2>&1 || return 0
    curl -s -o /dev/null --max-time 5 https://www.gstatic.com/generate_204 2>/dev/null
    [ "$?" != 6 ]
}

cmd_safety_loop() {
    mkrun
    if [ -f "$SAFETY_PID" ] && [ "$(cat "$SAFETY_PID")" != "$$" ] && kill -0 "$(cat "$SAFETY_PID")" 2>/dev/null; then
        exit 0
    fi
    echo "$$" > "$SAFETY_PID"
    dns_fail=0
    fw_fail=0
    while :; do
        sleep 10
        if bc_busy; then
            dns_fail=0
            fw_fail=0
            continue
        fi
        fw_on=0
        sh "$FW" status >/dev/null 2>&1 && fw_on=1
        dns_on=0
        [ "$(doh_redirect_active)" = 1 ] && dns_on=1
        if [ "$fw_on" = 0 ] && [ "$dns_on" = 0 ]; then
            rm -f "$SAFETY_PID"
            exit 0
        fi
        if [ "$fw_on" = 1 ] && ! engine_running; then
            fw_fail=$((fw_fail + 1))
            if [ "$fw_fail" -ge 2 ]; then
                mlog ctl ERROR "safety: firewall rules are active but no engine runs; removing them so traffic is not held"
                sh "$FW" stop >/dev/null 2>&1
                fw_fail=0
            fi
        else
            fw_fail=0
        fi
        if [ "$dns_on" = 1 ]; then
            if ! doh_running; then
                mlog ctl ERROR "safety: DoH proxy is not running; removing its DNS redirect"
                doh_drop_dns
                dns_fail=0
            elif dns_probe; then
                dns_fail=0
            else
                dns_fail=$((dns_fail + 1))
                if [ "$dns_fail" -ge 3 ]; then
                    mlog ctl ERROR "safety: DNS through the DoH proxy failed 3 checks in a row; removing the redirect so names resolve again"
                    doh_drop_dns
                    dns_fail=0
                fi
            fi
        else
            dns_fail=0
        fi
    done
}

ensure_safety() {
    if [ -f "$SAFETY_PID" ] && kill -0 "$(cat "$SAFETY_PID")" 2>/dev/null; then
        return 0
    fi
    nohup sh "$MODDIR/scripts/zapret-ctl.sh" safety-loop >/dev/null 2>&1 </dev/null &
}

cmd_emergency() {
    if bc_busy; then
        pkill -P "$(cat "$BC_PID")" 2>/dev/null
        kill "$(cat "$BC_PID")" 2>/dev/null
        rm -f "$BC_PID"
    fi
    set_wanted 0
    cmd_set TETHER_ENABLED 0 >/dev/null 2>&1
    network_clean "emergency"
    if [ -f "$BC_STATE" ]; then
        sed 's/^state=running/state=cancelled/' "$BC_STATE" > "$BC_STATE.tmp" && mv -f "$BC_STATE.tmp" "$BC_STATE"
    fi
    echo "network restored"
}

cmd_bc_services() {
    bc_targets | awk -F'|' '
        {
            if (!($1 in label)) { label[$1] = $2; order[++n] = $1 }
            if (index(" " hosts[$1] " ", " " $5 " ") == 0) hosts[$1] = hosts[$1] (hosts[$1] == "" ? "" : " ") $5
        }
        END { for (i = 1; i <= n; i++) print order[i] "|" label[order[i]] "|" hosts[order[i]] }
    '
}

cmd_bc_status() {
    st=idle; step=""; done=0; total=0; msg=""; was=0; started=""; updated=""; eng=""; dnsn=""
    if [ -f "$BC_STATE" ]; then
        while IFS= read -r line; do
            case "$line" in
                state=*)      st="${line#state=}" ;;
                step=*)       step="${line#step=}" ;;
                done=*)       done="${line#done=}" ;;
                total=*)      total="${line#total=}" ;;
                message=*)    msg="${line#message=}" ;;
                was_active=*) was="${line#was_active=}" ;;
                engine=*)     eng="${line#engine=}" ;;
                dns=*)        dnsn="${line#dns=}" ;;
                started=*)    started="${line#started=}" ;;
                updated=*)    updated="${line#updated=}" ;;
            esac
        done < "$BC_STATE"
    fi
    if [ "$st" = running ] && ! bc_busy && [ $(( $(date +%s) - ${updated:-0} )) -gt 20 ]; then
        st=error
        msg="Blockcheck stopped unexpectedly; network restored"
        mlog ctl ERROR "Blockcheck stopped unexpectedly; cleaning up its firewall and DNS changes"
        network_clean "blockcheck stopped unexpectedly" >/dev/null 2>&1
        sed 's/^state=running/state=error/' "$BC_STATE" > "$BC_STATE.tmp" && mv -f "$BC_STATE.tmp" "$BC_STATE"
    fi
    now=$(date +%s)
    elapsed=0
    if [ -n "$started" ]; then
        end=$now
        [ "$st" = running ] || end=${updated:-$now}
        elapsed=$((end - started))
    fi
    echo "bc_state=$st"
    echo "bc_step=$step"
    echo "bc_done=$done"
    echo "bc_total=$total"
    echo "bc_message=$msg"
    echo "bc_elapsed=$elapsed"
    echo "bc_engine=$eng"
    echo "bc_dns=$dnsn"
}

PKG="${ZAPRET_PKG_LIST:-/data/system/packages.list}"

pkg_key() {
    [ -f "$PKG" ] && ls -l "$PKG" 2>/dev/null | tr -s ' '
}

cmd_apps_list() {
    mkrun
    CACHE="$RUN_DIR/apps.list"
    KEYF="$RUN_DIR/apps.key"
    key=$(pkg_key)
    if [ -n "$key" ] && [ -f "$CACHE" ] && [ "$(cat "$KEYF" 2>/dev/null)" = "$key" ]; then
        cat "$CACHE"
        return 0
    fi
    USR="$RUN_DIR/user-packages.txt"
    HAVE_USR=0
    if command -v pm >/dev/null 2>&1; then
        pm list packages -3 2>/dev/null | sed -n 's/^package://p' | tr -d '\r' | sort -u > "$USR"
        HAVE_USR=1
    else
        : > "$USR"
    fi
    LIST="$RUN_DIR/apps.raw"
    if [ -f "$PKG" ]; then
        awk '$2>=10000 {print $1"|"$2}' "$PKG" | sort -u > "$LIST"
    elif [ "$HAVE_USR" = 1 ]; then
        pm list packages -U 2>/dev/null | sed -n 's/^package:\([^ ]*\) uid:\([0-9]*\).*/\1|\2/p' | sort -u > "$LIST"
    else
        die "no package list available (neither $PKG nor pm)"
    fi
    awk -F'|' -v LIST="$LIST" -v USRF="$USR" -v HAVE="$HAVE_USR" \
        -v LBL="$MODDIR/config/app-labels.txt" -v OVR="$MODDIR/config/app-names.txt" '
        function fallback(p,  n) {
            n = p; sub(/.*\./, "", n); gsub(/[_-]/, " ", n)
            return toupper(substr(n, 1, 1)) substr(n, 2)
        }
        BEGIN {
            while ((getline l < USRF) > 0) usr[l] = 1
            for (k = 1; k <= 2; k++) {
                f = (k == 1 ? LBL : OVR)
                while ((getline l < f) > 0) {
                    e = index(l, "=")
                    if (e > 1) lab[substr(l, 1, e - 1)] = substr(l, e + 1)
                }
            }
            while ((getline l < LIST) > 0) {
                split(l, a, "|")
                name = (a[1] in lab) ? lab[a[1]] : fallback(a[1])
                t = (HAVE == "1" && !(a[1] in usr)) ? "s" : "u"
                print a[1] "|" a[2] "|" name "|" t
            }
        }' > "$CACHE.tmp" && mv -f "$CACHE.tmp" "$CACHE"
    [ -n "$key" ] && echo "$key" > "$KEYF"
    cat "$CACHE"
}

app_busy() {
    [ -f "$APP_PID" ] || return 1
    grep -q '^state=running' "$APP_STATE" 2>/dev/null || return 1
    kill -0 "$(cat "$APP_PID")" 2>/dev/null
}

app_state_write() {
    mkrun
    {
        echo "state=$1"
        echo "message=$2"
        echo "dest=$3"
        echo "total=$4"
        echo "updated=$(date +%s)"
    } > "$APP_STATE.tmp" && mv -f "$APP_STATE.tmp" "$APP_STATE"
}

app_dest_ok() {
    case "$1" in
        /data/user/0/com.so.zapretksu/cache/updates/*.apk) ;;
        /data/data/com.so.zapretksu/cache/updates/*.apk) ;;
        *) return 1 ;;
    esac
    case "$1" in *..*|*" "*) return 1 ;; esac
    rest="${1#*/cache/updates/}"
    case "$rest" in */*|"") return 1 ;; esac
    return 0
}

app_candidates() {
    echo "$1"
    if [ "$MIRRORS_ENABLED" = 1 ]; then
        for m in $GH_MIRRORS; do echo "$m$1"; done
    fi
}

app_dl() {
    if command -v curl >/dev/null 2>&1; then
        capath=""
        [ -d /system/etc/security/cacerts ] && capath="--capath /system/etc/security/cacerts"
        curl -fsSL --connect-timeout 6 --max-time 900 --speed-limit 1024 --speed-time 20 $capath -o "$2" "$1"
    elif [ -x "$BB" ]; then
        "$BB" wget -q -T 8 -O "$2" "$1"
    else
        return 1
    fi
}

cmd_app_releases() {
    out=$(http_get "https://api.github.com/repos/soufied/zapret-ksu/releases?per_page=10") || die "module could not reach GitHub"
    printf '%s\n' "$out"
}

cmd_app_start() {
    url="${1:-}"; dest="${2:-}"; uid="${3:-}"; total="${4:-0}"
    case "$url" in https://*) ;; *) die "bad download url" ;; esac
    app_dest_ok "$dest" || die "bad destination"
    case "$uid" in ""|*[!0-9]*) die "bad uid" ;; esac
    case "$total" in ""|*[!0-9]*) total=0 ;; esac
    if app_busy; then
        echo "an app download is already running"
        return 1
    fi
    mkrun
    app_state_write running "starting" "$dest" "$total"
    MLOG_ECHO=0 sh "$MODDIR/scripts/zapret-ctl.sh" app-fetch-run "$url" "$dest" "$uid" "$total" >>"$LOG" 2>&1 </dev/null &
    echo $! > "$APP_PID"
    echo "started"
}

cmd_app_fetch_run() {
    url="$1"; dest="$2"; uid="$3"; total="$4"
    part="$dest.part"
    mkdir -p "$(dirname "$dest")" 2>/dev/null
    rm -f "$part"
    for u in $(app_candidates "$url"); do
        app_state_write running "downloading" "$dest" "$total"
        mlog ctl INFO "app update: GET $u"
        if app_dl "$u" "$part" && [ -s "$part" ] && [ "$(head -c 2 "$part")" = "PK" ]; then
            if mv -f "$part" "$dest" && chown "$uid:$uid" "$dest" && chmod 0644 "$dest"; then
                app_state_write done "downloaded" "$dest" "$total"
                mlog ctl INFO "app update downloaded: $(basename "$dest")"
                return 0
            fi
            rm -f "$part" "$dest"
            app_state_write error "could not place the APK for the installer" "$dest" "$total"
            return 1
        fi
        mlog ctl WARN "app update: failed $u"
    done
    rm -f "$part"
    app_state_write error "download failed on all mirrors" "$dest" "$total"
    mlog ctl ERROR "app update: download failed on all mirrors"
    return 1
}

cmd_app_status() {
    st=idle; msg=""; dest=""; total=0
    if [ -f "$APP_STATE" ]; then
        while IFS= read -r line; do
            case "$line" in
                state=*)   st="${line#state=}" ;;
                message=*) msg="${line#message=}" ;;
                dest=*)    dest="${line#dest=}" ;;
                total=*)   total="${line#total=}" ;;
            esac
        done < "$APP_STATE"
    fi
    if [ "$st" = running ] && ! app_busy; then
        st=error
        msg="download process stopped unexpectedly"
    fi
    bytes=0
    if [ "$st" = done ] && [ -f "$dest" ]; then
        bytes=$(wc -c < "$dest" 2>/dev/null)
    elif [ -f "$dest.part" ]; then
        bytes=$(wc -c < "$dest.part" 2>/dev/null)
    fi
    echo "app_state=$st"
    echo "app_message=$msg"
    echo "app_bytes=${bytes:-0}"
    echo "app_total=${total:-0}"
}

mirror_gh_ok() {
    case "$1" in https://?*/) ;; *) return 1 ;; esac
    case "$1" in *[!A-Za-z0-9./_~:-]*) return 1 ;; esac
    return 0
}

mirrors_save() {
    mkdir -p "$MODDIR/config" 2>/dev/null
    {
        echo "MIRRORS_ENABLED=$1"
        echo "GH_MIRRORS=\"$2\""
    } > "$MIRRORS_CONF.tmp" && mv -f "$MIRRORS_CONF.tmp" "$MIRRORS_CONF"
}

cmd_mirrors() {
    case "$1" in
        get)
            echo "enabled=$MIRRORS_ENABLED"
            echo "github=$GH_MIRRORS"
            ;;
        enabled)
            case "$2" in 0|1) ;; *) die "enabled must be 0 or 1" ;; esac
            mirrors_save "$2" "$GH_MIRRORS"
            ;;
        save)
            case "$2" in
                github)
                    for m in $3; do mirror_gh_ok "$m" || die "invalid GitHub mirror: $m"; done
                    mirrors_save "$MIRRORS_ENABLED" "$3"
                    ;;
                *) die "kind must be github" ;;
            esac
            ;;
        reset)
            mirrors_save "$MIRRORS_ENABLED" "$DEFAULT_GH_MIRRORS"
            ;;
        *) die "usage: mirrors get | enabled 0|1 | save github LIST | reset" ;;
    esac
}

http_get() {
    urls="$1"
    if [ "$MIRRORS_ENABLED" = 1 ]; then
        for m in $GH_MIRRORS; do urls="$urls $m$1"; done
    fi
    for url in $urls; do
        if command -v curl >/dev/null 2>&1; then
            out=$(curl -fsSL --connect-timeout 8 --max-time 20 "$url" 2>/dev/null)
        elif [ -x "$BB" ]; then
            out=$("$BB" wget -q -T 8 -O - "$url" 2>/dev/null)
        else
            return 1
        fi
        if [ -n "$out" ]; then
            echo "$out"
            return 0
        fi
    done
    return 1
}

gh_tag() {
    http_get "$1" | grep -o '"tag_name": *"[^"]*"' | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/'
}

cmd_latest_versions() {
    t1=$(gh_tag "https://api.github.com/repos/bol-van/zapret/releases/latest")
    t2=$(gh_tag "https://api.github.com/repos/bol-van/zapret2/releases/latest")
    t3=$(http_get "https://api.github.com/repos/Flowseal/zapret-discord-youtube/commits/main" | grep -o '"sha": *"[0-9a-f]\{40\}"' | head -n 1 | grep -o '[0-9a-f]\{40\}' | cut -c1-7)
    t4=$(gh_tag "https://api.github.com/repos/valnesfjord/tg-ws-proxy-rs/releases/latest")
    t5=$(gh_tag "https://api.github.com/repos/DNSCRYPT/dnscrypt-proxy/releases/latest")
    echo "latest_nfqws1=${t1:-unknown}"
    echo "latest_nfqws2=${t2:-unknown}"
    echo "latest_strategies=${t3:-unknown}"
    echo "latest_strategies1=$STRAT1_TAG"
    echo "latest_tgws=${t4:-unknown}"
    echo "latest_dnscrypt=${t5:-unknown}"
    echo "latest_checked=$(date +%s)"
}

cmd_installed_versions() {
    for c in nfqws1 nfqws2 strategies dnscrypt tgws; do
        echo "installed_$c=$(cat "$RUN_DIR/$c.version" 2>/dev/null)"
    done
    echo "installed_strategies1=$(cat "$RUN_DIR/strategies1.version" 2>/dev/null)"
}

DOH_PORT=5354
DOH_BIN="$MODDIR/bin/dnscrypt-proxy"
DOH_DIR="$RUN_DIR/doh"
DOH_TOML="$DOH_DIR/dnscrypt-proxy.toml"
DOH_PID="$RUN_DIR/doh.pid"
DOH_WATCH_PID="$RUN_DIR/doh-watch.pid"
DOH_LOG="$RUN_DIR/doh.log"
TG_BIN="$MODDIR/bin/tg-ws-proxy"
TG_PID="$RUN_DIR/tg.pid"
TG_LOG="$RUN_DIR/tg.log"
SAFETY_PID="$RUN_DIR/safety.pid"
DOH_BASE="$MODDIR/config/doh-providers.txt"
DOH_CUSTOM="$MODDIR/config/doh-custom.txt"
DOH_MERGED="$RUN_DIR/doh-providers.merged"
DOH_STAMPS="$DOH_BASE"
DOH_CUSTOM_MAX=16384
DOH_NFT_TABLE="zapret_doh"
DOH_IPT_CHAIN="ZAPRET_DOH"
DOH_V6=0

dns_merge_providers() {
    mkrun
    DOH_STAMPS="$DOH_BASE"
    [ -f "$DOH_CUSTOM" ] || return 0
    {
        tr -d '\r' < "$DOH_BASE"
        echo
        tr -d '\r' < "$DOH_CUSTOM" | awk -F'|' -v base="$DOH_BASE" '
            BEGIN { while ((getline l < base) > 0) { split(l, f, "|"); built[f[1]] = 1 } }
            !/^#/ && NF >= 7 && $1 != "" && !($1 in built) { print }
        '
    } > "$DOH_MERGED.tmp" 2>/dev/null && mv -f "$DOH_MERGED.tmp" "$DOH_MERGED" && DOH_STAMPS="$DOH_MERGED" || rm -f "$DOH_MERGED.tmp"
    return 0
}

doh_running() { [ -f "$DOH_PID" ] && kill -0 "$(cat "$DOH_PID")" 2>/dev/null; }

doh_stop_proc() {
    if [ -f "$DOH_WATCH_PID" ]; then kill "$(cat "$DOH_WATCH_PID")" 2>/dev/null; fi
    rm -f "$DOH_WATCH_PID"
    if [ -f "$DOH_PID" ]; then kill "$(cat "$DOH_PID")" 2>/dev/null; fi
    rm -f "$DOH_PID"
}

doh_ipt_bin() {
    for b in iptables-legacy iptables; do
        command -v "$b" >/dev/null 2>&1 && { echo "$b"; return 0; }
    done
    return 1
}

doh_v6_loopback() {
    grep -q '^00000000000000000000000000000001 ' /proc/net/if_inet6 2>/dev/null
}

doh_nft_redirect() {
    nft -f - >/dev/null 2>&1 <<NFT
table $1 $DOH_NFT_TABLE {
  chain out {
    type nat hook output priority -100; policy accept;
    udp dport 53 counter redirect to :$DOH_PORT
    tcp dport 53 counter redirect to :$DOH_PORT
  }
}
NFT
}

doh_ipt_redirect() {
    $1 -w 5 -t nat -N "$DOH_IPT_CHAIN" 2>/dev/null
    $1 -w 5 -t nat -F "$DOH_IPT_CHAIN" 2>/dev/null || return 1
    $1 -w 5 -t nat -A "$DOH_IPT_CHAIN" -p udp --dport 53 -j REDIRECT --to-ports "$DOH_PORT" || return 1
    $1 -w 5 -t nat -A "$DOH_IPT_CHAIN" -p tcp --dport 53 -j REDIRECT --to-ports "$DOH_PORT" || return 1
    $1 -w 5 -t nat -C OUTPUT -j "$DOH_IPT_CHAIN" 2>/dev/null || $1 -w 5 -t nat -I OUTPUT 1 -j "$DOH_IPT_CHAIN" || return 1
}

doh_rules_add() {
    DOH_V6=0
    if command -v nft >/dev/null 2>&1 && nft list tables >/dev/null 2>&1; then
        nft delete table ip "$DOH_NFT_TABLE" >/dev/null 2>&1
        nft delete table ip6 "$DOH_NFT_TABLE" >/dev/null 2>&1
        if doh_nft_redirect ip; then
            mlog ctl INFO "DNS redirect: IPv4 port 53 -> 127.0.0.1:$DOH_PORT (nftables)"
            if doh_v6_loopback && doh_nft_redirect ip6; then
                DOH_V6=1
                mlog ctl INFO "DNS redirect: IPv6 port 53 -> [::1]:$DOH_PORT (nftables)"
            fi
            return 0
        fi
        nft delete table ip "$DOH_NFT_TABLE" >/dev/null 2>&1
    fi
    IPT=$(doh_ipt_bin) || return 1
    doh_ipt_redirect "$IPT" || return 1
    mlog ctl INFO "DNS redirect: IPv4 port 53 -> 127.0.0.1:$DOH_PORT (iptables)"
    if doh_v6_loopback && command -v ip6tables >/dev/null 2>&1 && doh_ipt_redirect ip6tables; then
        DOH_V6=1
        mlog ctl INFO "DNS redirect: IPv6 port 53 -> [::1]:$DOH_PORT (iptables)"
    fi
    return 0
}

doh_rules_remove() {
    nft delete table ip "$DOH_NFT_TABLE" >/dev/null 2>&1
    nft delete table ip6 "$DOH_NFT_TABLE" >/dev/null 2>&1
    for IPT in iptables-legacy iptables ip6tables; do
        command -v "$IPT" >/dev/null 2>&1 || continue
        n=0
        while [ "$n" -lt 5 ] && $IPT -w 5 -t nat -D OUTPUT -j "$DOH_IPT_CHAIN" 2>/dev/null; do n=$((n + 1)); done
        $IPT -w 5 -t nat -F "$DOH_IPT_CHAIN" 2>/dev/null
        $IPT -w 5 -t nat -X "$DOH_IPT_CHAIN" 2>/dev/null
    done
    return 0
}

doh_redirect_active() {
    if nft list table ip "$DOH_NFT_TABLE" >/dev/null 2>&1; then echo 1; return; fi
    if IPT=$(doh_ipt_bin) && $IPT -w 5 -t nat -S "$DOH_IPT_CHAIN" >/dev/null 2>&1; then echo 1; return; fi
    echo 0
}

doh_queries() {
    n=0
    if nft list table ip "$DOH_NFT_TABLE" >/dev/null 2>&1; then
        n=$(nft list table ip "$DOH_NFT_TABLE" 2>/dev/null | sed -n 's/.*counter packets \([0-9]*\).*/\1/p' | awk '{s+=$1} END{print s+0}')
    elif IPT=$(doh_ipt_bin); then
        n=$($IPT -w 5 -t nat -L "$DOH_IPT_CHAIN" -v -n -x 2>/dev/null | awk 'NR>2{s+=$1} END{print s+0}')
    fi
    echo "${n:-0}"
}

doh_normalize() {
    out=""
    for id in $(echo "$1" | tr ',' ' '); do
        case "$id" in
            adguard|adguard-94-140-14-14-dns-adguard-dns-com) id=adguard-dns ;;
            controld-ads|controld-76-76-2-11-freedns-controld-com-p2) id=controld-76-76-2-11-p2 ;;
            controld-uncensored|controld-76-76-2-11-freedns-controld-com-uncensored) id=controld-p0 ;;
            cloudflare|cloudflare-1-0-0-1-dns-cloudflare-com|cloudflare-104-16-249-249-cloudflare-dns-com) id=cloudflare-dns-com ;;
            quad9|quad9-9-9-9-9-dns9-quad9-net-443) id=quad9-dns ;;
            custom-*) ;;
            *) grep -q "^$id|" "$DOH_BASE" 2>/dev/null || continue ;;
        esac
        out="$out${out:+ }$id"
    done
    [ -n "$out" ] || out="adguard-dns controld-76-76-2-11-p2 cloudflare-dns-com quad9-dns"
    echo "$out"
}

doh_render_toml() {
    mkdir -p "$DOH_DIR" || return 1
    names=""
    statics=""
    for id in $(echo "$1" | tr ',' ' '); do
        stamp=$(awk -F'|' -v i="$id" '$1==i {print $5; exit}' "$DOH_STAMPS" 2>/dev/null)
        [ -n "$stamp" ] || { mlog ctl WARN "DoH provider skipped (unknown or DoT-only): $id"; continue; }
        names="$names${names:+, }'$id'"
        statics="$statics[static.'$id']
stamp = '$stamp'
"
    done
    [ -n "$names" ] || return 1
    if [ "$2" = 1 ]; then
        listen="'127.0.0.1:$DOH_PORT', '[::1]:$DOH_PORT'"
    else
        listen="'127.0.0.1:$DOH_PORT'"
    fi
    {
        echo "listen_addresses = [$listen]"
        echo "server_names = [$names]"
        echo "ipv4_servers = true"
        echo "ipv6_servers = true"
        echo "dnscrypt_servers = false"
        echo "doh_servers = true"
        echo "require_dnssec = false"
        echo "require_nolog = false"
        echo "require_nofilter = false"
        echo "ignore_system_dns = true"
        echo "lb_strategy = 'p2'"
        echo "lb_estimator = true"
        echo "cache = true"
        echo "timeout = 5000"
        echo "log_level = 1"
        echo "use_syslog = false"
        echo ""
        printf '%s' "$statics"
    } > "$DOH_TOML"
}

doh_start_proxy() {
    doh_render_toml "$1" "$2" || return 2
    : > "$DOH_LOG"
    SSL_CERT_DIR=/system/etc/security/cacerts:/apex/com.android.conscrypt/cacerts \
        nohup "$DOH_BIN" -config "$DOH_TOML" >>"$DOH_LOG" 2>&1 </dev/null &
    pid=$!
    echo "$pid" > "$DOH_PID"
    sleep 2
    kill -0 "$pid" 2>/dev/null
}

doh_wait_ready() {
    n=0
    while [ "$n" -lt 20 ]; do
        doh_running || return 1
        if grep -Eqi 'is ready|lowest initial latency|live servers: [1-9]' "$DOH_LOG" 2>/dev/null; then
            return 0
        fi
        sleep 1
        n=$((n + 1))
    done
    return 1
}

doh_save_private_dns() {
    mkrun
    {
        echo "mode=$(settings get global private_dns_mode 2>/dev/null)"
        echo "host=$(settings get global private_dns_specifier 2>/dev/null)"
    } > "$RUN_DIR/doh-prev-dns"
}

doh_restore_private_dns() {
    [ -f "$RUN_DIR/doh-prev-dns" ] || return 0
    mode=$(sed -n 's/^mode=//p' "$RUN_DIR/doh-prev-dns")
    host=$(sed -n 's/^host=//p' "$RUN_DIR/doh-prev-dns")
    if [ "$mode" = hostname ] && [ -n "$host" ] && [ "$host" != null ]; then
        settings put global private_dns_specifier "$host" >/dev/null 2>&1
        settings put global private_dns_mode hostname >/dev/null 2>&1
    else
        case "$mode" in ""|null) mode=automatic ;; esac
        settings put global private_dns_mode "$mode" >/dev/null 2>&1
    fi
    rm -f "$RUN_DIR/doh-prev-dns"
    mlog ctl INFO "Private DNS restored to ${mode}"
}

cmd_doh_start() {
    rm -f "$RUN_DIR/private-dns.cache"
    [ -x "$DOH_BIN" ] || die "dnscrypt-proxy is not installed: use Components -> dnscrypt-proxy"
    providers=$(doh_normalize "$(conf_get DOH_PROVIDERS)")
    doh_stop_proc
    mkrun
    want6=0
    doh_v6_loopback && want6=1
    if ! doh_start_proxy "$providers" "$want6"; then
        rm -f "$DOH_PID"
        if [ "$want6" = 1 ]; then
            mlog ctl WARN "dnscrypt-proxy did not start with IPv6 loopback; retrying with IPv4 only"
            doh_start_proxy "$providers" 0 || { rm -f "$DOH_PID"; tail -n 3 "$DOH_LOG" 2>/dev/null | while read -r l; do mlog ctl ERROR "dnscrypt-proxy: $l"; done; die "dnscrypt-proxy exited at startup; see the Logs tab (filter Control)"; }
        else
            tail -n 3 "$DOH_LOG" 2>/dev/null | while read -r l; do mlog ctl ERROR "dnscrypt-proxy: $l"; done
            die "dnscrypt-proxy exited at startup; see the Logs tab (filter Control)"
        fi
    fi
    if ! doh_wait_ready; then
        tail -n 5 "$DOH_LOG" 2>/dev/null | while read -r l; do mlog ctl ERROR "dnscrypt-proxy: $l"; done
        doh_stop_proc
        die "DoH proxy has no working upstream (TLS or network); DNS was not changed. See Logs → Control"
    fi
    if ! doh_rules_add; then
        doh_stop_proc
        doh_rules_remove
        die "could not redirect DNS on this kernel (nat/REDIRECT unavailable)"
    fi
    if [ "$(settings get global private_dns_mode 2>/dev/null)" != off ]; then
        doh_save_private_dns
        settings put global private_dns_mode off >/dev/null 2>&1
        mlog ctl INFO "Private DNS turned off so DNS goes through the DoH proxy"
    fi
    doh_publish_ips "$providers"
    nohup sh "$MODDIR/scripts/zapret-ctl.sh" doh-watch >/dev/null 2>&1 </dev/null &
    echo "$!" > "$DOH_WATCH_PID"
    cmd_set DOH_ENABLED 1 >/dev/null
    mlog ctl INFO "DoH proxy started (pid $pid, IPv6 $DOH_V6): $providers"
    ensure_safety
    echo "DoH proxy running on 127.0.0.1:$DOH_PORT"
}

doh_publish_ips() {
    mkrun
    : > "$RUN_DIR/doh-ips.txt"
    for id in $1; do
        awk -F'|' -v i="$id" '$1==i && $6 != "" {print $6; exit}' "$DOH_STAMPS" 2>/dev/null >> "$RUN_DIR/doh-ips.txt"
    done
    if sh "$FW" status >/dev/null 2>&1; then
        sh "$FW" restart >/dev/null 2>&1
    fi
}

doh_forget_ips() {
    rm -f "$RUN_DIR/doh-ips.txt"
    if sh "$FW" status >/dev/null 2>&1; then
        sh "$FW" restart >/dev/null 2>&1
    fi
}

cmd_doh_stop() {
    rm -f "$RUN_DIR/private-dns.cache"
    doh_stop_proc
    doh_rules_remove
    doh_forget_ips
    doh_restore_private_dns
    cmd_set DOH_ENABLED 0 >/dev/null 2>&1
    mlog ctl INFO "DoH proxy stopped; DNS redirect removed"
    echo "DoH proxy stopped"
}

tg_running() { [ -f "$TG_PID" ] && kill -0 "$(cat "$TG_PID")" 2>/dev/null; }

tg_stop_proc() {
    if [ -f "$TG_PID" ]; then kill "$(cat "$TG_PID")" 2>/dev/null; fi
    rm -f "$TG_PID"
}

tg_port() {
    p=$(conf_get TG_PORT)
    echo "${p:-1443}"
}

tg_lan_ip() {
    addr=$(ip -4 addr show wlan0 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -n 1)
    [ -n "$addr" ] || addr=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)
    echo "$addr"
}

tg_new_secret() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n'
}

tg_feature_args() {
    a=""
    if [ "$(conf_get TG_TRANSPARENT)" = 1 ]; then
        iface=$(conf_get TG_TRANSPARENT_IFACE)
        a="$a --transparent --transparent-interface ${iface:-br-lan}"
        tp=$(conf_get TG_TRANSPARENT_PORT)
        if [ -n "$tp" ]; then a="$a --transparent-port $tp"; fi
    fi
    if [ "$(conf_get TG_SOCKS)" = 1 ]; then
        a="$a --socks-enabled --socks-port $(conf_get TG_SOCKS_PORT)"
    fi
    cf=$(conf_get TG_CF_DOMAIN)
    if [ -n "$cf" ]; then a="$a --cf-domain $cf"; fi
    cw=$(conf_get TG_CF_WORKER_DOMAIN)
    if [ -n "$cw" ]; then a="$a --cf-worker-domain $cw"; fi
    if [ "$(conf_get TG_CF_BALANCE)" = 1 ]; then a="$a --cf-balance"; fi
    if [ "$(conf_get TG_CF_DISABLE_TLS)" = 1 ]; then a="$a --cf-disable-tls"; fi
    echo "$a"
}

cmd_tg_start() {
    [ -f "$TG_BIN" ] || die "tg-ws-proxy is not installed: download tgws in Tools -> Updates"
    chmod 0755 "$TG_BIN" 2>/dev/null
    port=$(tg_port)
    secret=$(conf_get TG_SECRET)
    if [ -z "$secret" ]; then
        secret=$(tg_new_secret)
        cmd_set TG_SECRET "$secret" >/dev/null || die "could not save TG_SECRET"
    fi
    host=127.0.0.1
    link_ip=127.0.0.1
    if [ "$(conf_get TG_LAN)" = 1 ]; then
        link_ip=$(tg_lan_ip)
        [ -n "$link_ip" ] || die "no Wi-Fi address found for TG_LAN"
        host=0.0.0.0
    fi
    tg_stop_proc
    mkrun
    set -- --host "$host" --port "$port" --secret "$secret" --link-ip "$link_ip" --log-file "$TG_LOG"
    if [ "$(conf_get TG_DEFAULT_DOMAINS)" = 1 ]; then set -- "$@" --default-domains; fi
    set -- "$@" $(tg_feature_args)
    nohup "$TG_BIN" "$@" >/dev/null 2>&1 </dev/null &
    pid=$!
    echo "$pid" > "$TG_PID"
    sleep 2
    if ! kill -0 "$pid" 2>/dev/null; then
        rm -f "$TG_PID"
        tail -n 3 "$TG_LOG" 2>/dev/null | while read -r l; do mlog ctl ERROR "tg-ws-proxy: $l"; done
        die "tg-ws-proxy exited at startup; see the Logs tab (filter Control)"
    fi
    mlog ctl INFO "TG WS Proxy started on $host:$port (link IP $link_ip)"
    echo "TG WS Proxy running on $host:$port"
}

cmd_tg_stop() {
    tg_stop_proc
    mlog ctl INFO "TG WS Proxy stopped"
    echo "TG WS Proxy stopped"
}

tg_print_link() {
    [ -x "$TG_BIN" ] || return 0
    secret=$(conf_get TG_SECRET)
    [ -n "$secret" ] || return 0
    link_ip=127.0.0.1
    if [ "$(conf_get TG_LAN)" = 1 ]; then
        link_ip=$(tg_lan_ip)
        [ -n "$link_ip" ] || return 0
    fi
    "$TG_BIN" --print-links --port "$(tg_port)" --secret "$secret" --link-ip "$link_ip" 2>/dev/null </dev/null |
        awk -F'\t' 'NR == 1 { print $3 }'
}

cmd_tg_status() {
    installed=0
    [ -x "$TG_BIN" ] && installed=1
    running=0
    tg_running && running=1
    lan=$(conf_get TG_LAN)
    lan=${lan:-0}
    host=127.0.0.1
    [ "$lan" = 1 ] && host=$(tg_lan_ip)
    echo "tg_installed=$installed"
    echo "tg_version=$(cat "$RUN_DIR/tgws.version" 2>/dev/null)"
    echo "tg_running=$running"
    echo "tg_port=$(tg_port)"
    echo "tg_secret=$(conf_get TG_SECRET)"
    echo "tg_lan=$lan"
    echo "tg_auto=$(conf_get TG_AUTO_START)"
    echo "tg_default=$(conf_get TG_DEFAULT_DOMAINS)"
    echo "tg_host=${host:-127.0.0.1}"
    echo "tg_link=$(tg_print_link)"
    echo "tg_transparent=$(conf_get TG_TRANSPARENT)"
    echo "tg_transparent_iface=$(conf_get TG_TRANSPARENT_IFACE)"
    echo "tg_transparent_port=$(conf_get TG_TRANSPARENT_PORT)"
    echo "tg_socks=$(conf_get TG_SOCKS)"
    echo "tg_socks_port=$(conf_get TG_SOCKS_PORT)"
    echo "tg_cf_domain=$(conf_get TG_CF_DOMAIN)"
    echo "tg_cf_worker_domain=$(conf_get TG_CF_WORKER_DOMAIN)"
    echo "tg_cf_balance=$(conf_get TG_CF_BALANCE)"
    echo "tg_cf_disable_tls=$(conf_get TG_CF_DISABLE_TLS)"
}

cmd_tg_log() {
    tail -n "${1:-80}" "$TG_LOG" 2>/dev/null
}

cmd_tg_check() {
    [ -x "$TG_BIN" ] || die "tg-ws-proxy is not installed: download tgws in Tools -> Updates"
    set -- --check --port "$(tg_port)" --secret "$(conf_get TG_SECRET)"
    if [ "$(conf_get TG_DEFAULT_DOMAINS)" = 1 ]; then set -- "$@" --default-domains; fi
    set -- "$@" $(tg_feature_args)
    if command -v timeout >/dev/null 2>&1; then
        timeout 120 "$TG_BIN" "$@" 2>&1 </dev/null
    else
        "$TG_BIN" "$@" 2>&1 </dev/null
    fi
    echo "exit code $?"
}

cmd_doh_watch() {
    mkrun
    echo "$$" > "$DOH_WATCH_PID"
    while :; do
        sleep 10
        if ! doh_running; then
            mlog ctl ERROR "DoH proxy stopped unexpectedly; DNS redirect removed so DNS keeps working"
            doh_rules_remove
            doh_forget_ips
            doh_restore_private_dns
            rm -f "$DOH_PID" "$DOH_WATCH_PID"
            cmd_set DOH_ENABLED 0 >/dev/null 2>&1
            exit 0
        fi
    done
}

cmd_doh_status() {
    echo "doh_running=$(doh_running && echo 1 || echo 0)"
    echo "doh_enabled=$(conf_get DOH_ENABLED)"
    echo "doh_auto_start=$(conf_get DOH_AUTO_START)"
    echo "doh_providers=$(doh_normalize "$(conf_get DOH_PROVIDERS)")"
    echo "doh_redirect=$(doh_redirect_active)"
    echo "doh_queries=$(doh_queries)"
    echo "doh_binary=$([ -x "$DOH_BIN" ] && echo yes || echo no)"
    echo "doh_version=$(cat "$RUN_DIR/dnscrypt.version" 2>/dev/null)"
    echo "doh_port=$DOH_PORT"
    echo "doh_ipv6=$(doh_v6_loopback && echo 1 || echo 0)"
    echo "doh_errors=$(tail -n 300 "$DOH_LOG" 2>/dev/null | grep -ciE 'error|timeout|refused|failed')"
}

dns_doh() {
    u=$(awk -F'|' -v i="$1" '$1==i {print $3; exit}' "$DOH_STAMPS" 2>/dev/null)
    [ -n "$u" ] || return 1
    echo "$u"
}

dns_dot() {
    d=$(awk -F'|' -v i="$1" '$1==i {print $4; exit}' "$DOH_STAMPS" 2>/dev/null)
    [ -n "$d" ] || return 1
    echo "$d"
}

dns_ids_all() {
    awk -F'|' '!/^#/ && NF>=5 && $3 != "" && $5 != "" {printf "%s ", $1}' "$DOH_STAMPS" 2>/dev/null
}

cmd_dns_providers() {
    awk -F'|' '!/^#/ && NF>=5 {g = (NF >= 7 && $7 != "") ? $7 : "Public"; print $1"|"$2"|"$3"|"$4"|"g}' "$DOH_STAMPS" 2>/dev/null
}
DNS_JOB_STATE="$RUN_DIR/dns-job.state"
DNS_JOB_OUT="$RUN_DIR/dns-job.out"
DNS_JOB_PID="$RUN_DIR/dns-job.pid"

dns_job_running() {
    [ "$(cat "$DNS_JOB_STATE" 2>/dev/null)" = running ] || return 1
    [ -f "$DNS_JOB_PID" ] && kill -0 "$(cat "$DNS_JOB_PID")" 2>/dev/null
}

dns_job_fail() {
    echo "error" > "$DNS_JOB_STATE"
    echo "$1" > "$DNS_JOB_OUT"
    mlog ctl ERROR "provider test: $1"
    return 1
}

dns_job_work() {
    mode="$1"
    ids=$(echo "$2" | tr ',' ' ')
    [ -n "$ids" ] || ids=$(dns_ids_all)
    echo "running" > "$DNS_JOB_STATE"
    [ -n "$ids" ] || dns_job_fail "no providers are listed in config/doh-providers.txt" || return 1
    ranked=$(dns_ranked "$ids")
    picks=""
    if [ "$mode" = best3 ]; then
        orgs=$(dns_org_map)
        answering=$(echo "$ranked" | awk -F'|' '$3>0 {print $1}')
        [ -n "$answering" ] || dns_job_fail "no provider answered; providers unchanged" || return 1
        used=""
        n=0
        for pass in 1 2; do
            for p in $answering; do
                [ "$n" -ge 3 ] && break
                case " $picks " in *" $p "*) continue ;; esac
                org=$(echo "$orgs" | awk -F'|' -v i="$p" '$1==i {print $2; exit}')
                if [ "$pass" = 1 ]; then
                    case " $used " in *" $org "*) continue ;; esac
                fi
                picks="$picks $p"
                used="$used $org"
                n=$((n + 1))
            done
        done
        picks=$(echo $picks)
        csv=$(echo "$picks" | tr ' ' ',')
        cmd_set DOH_PROVIDERS "$csv" >/dev/null || dns_job_fail "could not save the providers" || return 1
        mlog ctl INFO "Best 3 DoH providers saved: $csv"
    fi
    {
        echo "$ranked" | while IFS='|' read -r id avg ok tot st; do
            [ -n "$id" ] || continue
            pick=0
            case " $picks " in *" $id "*) pick=1 ;; esac
            echo "$id|$avg|$ok|$tot|$st|$pick"
        done
    } > "$DNS_JOB_OUT.tmp"
    mv -f "$DNS_JOB_OUT.tmp" "$DNS_JOB_OUT"
    echo "done" > "$DNS_JOB_STATE"
    if [ "$mode" = best3 ] && doh_running; then
        ( cmd_doh_stop >/dev/null 2>&1; cmd_doh_start >/dev/null 2>&1 ) || mlog ctl WARN "DoH proxy did not restart with the new providers"
    fi
    return 0
}

cmd_dns_job() {
    case "${2:-}" in
        start)
            if dns_job_running; then
                echo "a provider test is already running"
                return 1
            fi
            mode="${3:-test}"
            case "$mode" in test|best3) ;; *) die "mode must be test or best3" ;; esac
            mkrun
            rm -f "$DNS_JOB_OUT"
            echo "running" > "$DNS_JOB_STATE"
            nohup sh "$MODDIR/scripts/zapret-ctl.sh" dns-job run "$mode" "${4:-}" >/dev/null 2>&1 </dev/null &
            echo "$!" > "$DNS_JOB_PID"
            echo "started"
            ;;
        run) dns_job_work "${3:-test}" "${4:-}" ;;
        status)
            st=$(cat "$DNS_JOB_STATE" 2>/dev/null || echo idle)
            if [ "$st" = running ] && [ -f "$DNS_JOB_PID" ] && ! dns_job_running; then
                st=error
                echo "error" > "$DNS_JOB_STATE"
                echo "the provider test stopped unexpectedly" > "$DNS_JOB_OUT"
            fi
            echo "job_state=$st"
            [ -f "$DNS_JOB_OUT" ] && cat "$DNS_JOB_OUT"
            ;;
        *) die "usage: dns-job start test|best3 [ids] | status" ;;
    esac
    return 0
}

cmd_dns_status() {
    mode=$(settings get global private_dns_mode 2>/dev/null)
    host=$(settings get global private_dns_specifier 2>/dev/null)
    echo "private_dns_mode=${mode:-unset}"
    echo "private_dns_host=${host:-}"
    cmd_doh_status
}

DNS_SAMPLES=3
DNS_PROBE_Q="AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB"

dns_bench_one() {
    p="$1"
    out="$2"
    url=$(dns_doh "$p") || { echo "$p|0|0|$DNS_SAMPLES|failed" > "$out"; return 0; }
    ok=0
    sum=0
    i=0
    while [ "$i" -lt "$DNS_SAMPLES" ]; do
        i=$((i + 1))

        r=$(curl -s -o /dev/null -w '%{http_code} %{time_namelookup} %{time_connect}' \
            --connect-timeout 3 --max-time 5 "$url?dns=$DNS_PROBE_Q" 2>/dev/null)
        set -- $r
        code=${1:-0}
        dns_t=${2:-0}
        conn_t=${3:-0}
        case "$dns_t$conn_t" in *[!0-9.]*) continue ;; esac
        if [ "$code" = 200 ]; then
            ms=$(awk "BEGIN{d=$conn_t-$dns_t; if (d<0) d=0; printf \"%d\", d*1000}" 2>/dev/null)
            ok=$((ok + 1))
            sum=$((sum + ${ms:-0}))
        fi
    done
    avg=0
    [ "$ok" -gt 0 ] && avg=$((sum / ok))
    st=failed
    [ "$ok" -gt 0 ] && st=partial
    [ "$ok" -eq "$DNS_SAMPLES" ] && st=ok
    echo "$p|$avg|$ok|$DNS_SAMPLES|$st" > "$out"
}

dns_bench_all() {
    tmp="$RUN_DIR/dns-test"
    rm -rf "$tmp"
    mkdir -p "$tmp"
    for p in $1; do
        case "$p" in ''|*[!A-Za-z0-9._-]*) continue ;; esac
        dns_bench_one "$p" "$tmp/$p" &
    done
    wait
    for f in "$tmp"/*; do [ -f "$f" ] && cat "$f"; done
    rm -rf "$tmp"
}

dns_ranked() {
    dns_bench_all "$1" | sort -t'|' -k3,3nr -k2,2n
}

dns_org_map() {
    awk -F'|' '!/^#/ && NF>=5 { split($2, a, " "); print $1 "|" a[1] }' "$DOH_STAMPS" 2>/dev/null
}

cmd_dns_apply() {
    rm -f "$RUN_DIR/private-dns.cache"
    name="${2:-}"
    if [ "$name" = off ]; then
        settings put global private_dns_mode off
        mlog ctl INFO "Private DNS turned off"
        echo "Private DNS off"
        return 0
    fi
    host=$(dns_dot "$name") || die "unknown provider: $name"
    if doh_running || [ "$(conf_get DOH_ENABLED)" = 1 ]; then cmd_doh_stop >/dev/null; fi
    settings put global private_dns_specifier "$host" || die "could not set the Private DNS host"
    settings put global private_dns_mode hostname || die "could not enable Private DNS"
    mlog ctl INFO "Private DNS set to $host ($name)"
    echo "Private DNS: $host"
}

cmd_dns_fastest() {
    best=""
    for p in $(dns_ranked "${2:-$(dns_ids_all)}" | awk -F'|' '$3>0 {print $1}'); do
        if dns_dot "$p" >/dev/null 2>&1; then best=$p; break; fi
    done
    [ -n "$best" ] || die "no provider with a Private DNS host answered; Private DNS unchanged"
    cmd_dns_apply x "$best"
}

cmd_dns_custom() {
    case "${2:-}" in
        set)
            b64_in="${3:-}"
            [ -n "$b64_in" ] || die "usage: dns-custom set BASE64"
            case "$b64_in" in *[!A-Za-z0-9+/=]*) die "custom servers are not valid base64" ;; esac
            mkrun
            printf '%s' "$b64_in" > "$RUN_DIR/doh-custom.b64"
            tmp="$RUN_DIR/doh-custom.new"
            if ! b64 -d "$RUN_DIR/doh-custom.b64" > "$tmp" 2>/dev/null; then
                rm -f "$tmp" "$RUN_DIR/doh-custom.b64"
                die "custom servers are not valid base64"
            fi
            rm -f "$RUN_DIR/doh-custom.b64"
            size=$(wc -c < "$tmp")
            if [ "$size" -gt "$DOH_CUSTOM_MAX" ]; then
                rm -f "$tmp"
                die "custom servers are larger than 16 KB"
            fi
            tr -d '\r' < "$tmp" > "$tmp.clean" && mv -f "$tmp.clean" "$tmp"
            bad=$(awk -F'|' -v base="$DOH_BASE" '
                BEGIN { while ((getline l < base) > 0) { split(l, f, "|"); built[f[1]] = 1 } }
                /^[[:space:]]*$/ { next }
                NF != 7 { print NR ": expected 7 fields"; exit }
                $1 !~ /^[a-z0-9-]+$/ { print NR ": id must use lowercase letters, digits and dashes"; exit }
                $1 in built { print NR ": id " $1 " is already a built-in server"; exit }
                $1 in seen { print NR ": duplicate id " $1; exit }
                $2 == "" { print NR ": name is empty"; exit }
                $7 != "Custom" { print NR ": group must be Custom"; exit }
                { seen[$1] = 1 }
            ' "$tmp")
            if [ -n "$bad" ]; then
                rm -f "$tmp"
                die "custom servers, line $bad"
            fi
            cp -f "$tmp" "$DOH_CUSTOM.new" && mv -f "$DOH_CUSTOM.new" "$DOH_CUSTOM" || { rm -f "$tmp"; die "could not write doh-custom.txt"; }
            rm -f "$tmp"
            dns_merge_providers
            mlog ctl INFO "custom DNS servers saved"
            echo "saved"
            ;;
        *) die "usage: dns-custom set BASE64" ;;
    esac
    return 0
}

cmd_backup_export() {
    dest="${2:-/storage/emulated/0/Download/zapret-ksu-backup-$(date +%Y%m%d-%H%M%S).tar.gz}"
    case "$dest" in
        /*) ;;
        *) die "destination must be a full path starting with /" ;;
    esac
    case "$dest" in *..*) die "destination may not contain .." ;; esac
    mkrun
    list=""
    for p in config/zapret.conf config/blockcheck-targets.txt zapret1/lists; do
        [ -e "$MODDIR/$p" ] && list="$list $p"
    done
    [ -n "$list" ] || die "nothing to back up"
    tmp="$RUN_DIR/backup.tar.gz"
    (cd "$MODDIR" && bbx tar -czf "$tmp" $list) || die "could not create the archive"
    mkdir -p "$(dirname "$dest")" && mv -f "$tmp" "$dest" && chmod 644 "$dest" || die "cannot write $dest"
    mlog ctl INFO "backup exported to $dest"
    echo "backup written to $dest ($(wc -c < "$dest") bytes)"
}

cmd_backup_import() {
    src="${2:-}"
    case "$src" in
        /*) ;;
        *) die "give the full path of the backup, starting with /" ;;
    esac
    [ -f "$src" ] || die "no such file: $src"
    [ -L "$src" ] && die "symlinks are not allowed"
    entries=$(bbx tar -tzf "$src" 2>/dev/null) || die "not a valid backup archive"
    [ -n "$entries" ] || die "the backup is empty"
    if bbx tar -tvzf "$src" 2>/dev/null | grep -q '^[lh]'; then
        die "the backup contains links; refusing to restore it"
    fi
    bad=$(echo "$entries" | while IFS= read -r e; do
        case "$e" in
            /*|*..*) echo "$e" ;;
            config/*|zapret1/lists/*) ;;
            *) echo "$e" ;;
        esac
    done)
    [ -z "$bad" ] || die "backup contains unexpected paths: $(echo "$bad" | head -n 1)"
    tmpd="$RUN_DIR/restore"
    rm -rf "$tmpd"
    mkdir -p "$tmpd" || die "cannot create $tmpd"
    bbx tar -xzf "$src" -C "$tmpd" || { rm -rf "$tmpd"; die "extraction failed"; }
    if [ -f "$tmpd/config/zapret.conf" ] && ! sh -n "$tmpd/config/zapret.conf"; then
        rm -rf "$tmpd"
        die "the backup's zapret.conf has a syntax error; nothing restored"
    fi
    ts=$(date +%Y%m%d-%H%M%S)
    [ -f "$CONF" ] && cp -f "$CONF" "$CONF.bak-$ts"
    [ -d "$tmpd/config" ] && cp -f "$tmpd/config/"* "$MODDIR/config/" 2>/dev/null
    for d in zapret1/lists; do
        if [ -d "$tmpd/$d" ]; then
            mkdir -p "$MODDIR/$d" && cp -rf "$tmpd/$d/." "$MODDIR/$d/"
        fi
    done
    rm -rf "$tmpd"
    mlog ctl INFO "backup restored from $src (previous config kept as zapret.conf.bak-$ts)"
    echo "backup restored; previous config saved as zapret.conf.bak-$ts"
    echo "restart the firewall to apply the restored settings"
}

cmd_interfaces() {
    for d in /sys/class/net/*; do
        n="${d##*/}"
        [ "$n" = lo ] && continue
        echo "$n"
    done
    return 0
}

cmd_log_clear() {
    : > "$LOG" 2>/dev/null
    rm -f "$LOG.1"
    echo "log cleared"
}

cmd_log() {
    n="${1:-100}"
    case "$n" in ''|*[!0-9]*) die "log line count must be a number" ;; esac
    [ -f "$LOG" ] || { echo "(no log yet)"; return 0; }
    tail -n "$n" "$LOG"
}

cmd_bc_report() {
    echo "=== zapret-ksu Blockcheck report ==="
    echo "module_version=$(sed -n 's/^version=//p' "$MODDIR/module.prop")"
    cmd_bc_status
    echo "--- results: name|ok|checks|http|tls12|tls13|quic|avg_ms|note|ping_ok|ping_total|domains (comma-separated) ---"
    bc_results
    echo "--- blockcheck.log ---"
    if [ -f "$RUN_DIR/blockcheck.log" ]; then tail -n 400 "$RUN_DIR/blockcheck.log"; else echo "(no log yet)"; fi
}

bc_results() {
    [ -f "$BC_RESULTS" ] && cat "$BC_RESULTS"
    return 0
}

cmd_snapshot() {
    cmd_status
    echo "---UPDATE---"
    cmd_update_status
    echo "---BLOCKCHECK---"
    cmd_bc_status
    echo "---BCRESULTS---"
    bc_results
    echo "---LOG---"
    cmd_log "${1:-200}"
}

Z1_USER_LIST="$Z1_LISTS/list-general-user.txt"

svc_valid_domain() {
    case "$1" in
        ""|.*|*.|*..*|-*|*-|*[!A-Za-z0-9.-]*) return 1 ;;
    esac
    case "$1" in
        *.*) return 0 ;;
        *) return 1 ;;
    esac
}

Z1_SMART_LIST="$Z1_LISTS/list-general-user-smart.txt"

smart_ensure() {
    [ -f "$Z1_SMART_LIST" ] && return 0
    mkdir -p "$Z1_LISTS" || return 1
    [ -f "$Z1_USER_LIST" ] || : > "$Z1_USER_LIST" || return 1
    tr -d '\r' < "$Z1_USER_LIST" > "$Z1_SMART_LIST.tmp" && mv -f "$Z1_SMART_LIST.tmp" "$Z1_SMART_LIST" || return 1
    mlog ctl INFO "Smart Mode: created list-general-user-smart.txt"
}

svc_has_in() {
    [ -f "$1" ] && tr -d '\r' < "$1" | grep -qxF "$2"
}

svc_has_line() {
    svc_has_in "$Z1_USER_LIST" "$1"
}

edit_list_service() {
    lf="$1"
    want="$2"
    doms="$3"
    [ -f "$lf" ] || : > "$lf" || return 1
    tmp="$lf.tmp"
    if [ "$want" = on ]; then
        {
            tr -d '\r' < "$lf" | awk 1
            for d in $doms; do
                svc_has_in "$lf" "$d" || echo "$d"
            done
        } > "$tmp" || return 1
    else
        tr -d '\r' < "$lf" | awk -v d="$doms" '
            BEGIN { n = split(d, a, " "); for (i = 1; i <= n; i++) drop[a[i]] = 1 }
            !($0 in drop)
        ' > "$tmp" || return 1
    fi
    mv -f "$tmp" "$lf"
}

cmd_lists_services() {
    nl=$(printf '\n.'); nl=${nl%.}
    user=$([ -f "$Z1_USER_LIST" ] && tr -d '\r' < "$Z1_USER_LIST" 2>/dev/null)
    user="$nl$user$nl"
    cmd_bc_services | while IFS='|' read -r key label doms; do
        on=1
        for d in $doms; do
            case "$user" in *"$nl$d$nl"*) ;; *) on=0; break ;; esac
        done
        echo "$key|$label|$on|$doms"
    done
}

cmd_lists_service() {
    key="$1"
    want="$2"
    case "$key" in
        ""|*[!a-z0-9]*) die "invalid service key: $key" ;;
    esac
    case "$want" in
        on|off) ;;
        *) die "usage: lists-service KEY on|off" ;;
    esac
    line=$(cmd_bc_services | awk -F'|' -v k="$key" '$1 == k { print; exit }')
    [ -n "$line" ] || die "unknown service: $key"
    doms=$(echo "$line" | cut -d'|' -f3)
    label=$(echo "$line" | cut -d'|' -f2)

    mkdir -p "$Z1_LISTS" || die "cannot create the zapret 1 lists folder"
    [ -f "$Z1_USER_LIST" ] || : > "$Z1_USER_LIST" || die "cannot create list-general-user.txt"
    edit_list_service "$Z1_USER_LIST" "$want" "$doms" || die "cannot update list-general-user.txt"
    if [ -f "$Z1_SMART_LIST" ]; then
        edit_list_service "$Z1_SMART_LIST" "$want" "$doms" || die "cannot update list-general-user-smart.txt"
    fi
    mlog ctl INFO "zapret 1 list: $label $want"
    echo "$key $want"
}

cmd_lists_domain() {
    op="$1"
    d=$(printf '%s' "$2" | tr 'A-Z' 'a-z' | tr -d ' \t\r')
    d="${d#http://}"
    d="${d#https://}"
    d="${d%%/*}"
    svc_valid_domain "$d" || die "not a valid domain: $2"
    mkdir -p "$Z1_LISTS" || die "cannot create the zapret 1 lists folder"
    [ -f "$Z1_USER_LIST" ] || : > "$Z1_USER_LIST" || die "cannot create list-general-user.txt"
    case "$op" in
        add)
            if svc_has_line "$d"; then
                echo "$d already listed"
                return 0
            fi
            want=on ;;
        remove) want=off ;;
        *) die "usage: lists-domain add|remove DOMAIN" ;;
    esac
    edit_list_service "$Z1_USER_LIST" "$want" "$d" || die "cannot update list-general-user.txt"
    if [ -f "$Z1_SMART_LIST" ]; then
        edit_list_service "$Z1_SMART_LIST" "$want" "$d" || die "cannot update list-general-user-smart.txt"
    fi
    mlog ctl INFO "zapret 1 list: $op $d"
    echo "$op $d"
}

cmd_smart() {
    case "${1:-}" in
        status)
            if [ -f "$Z1_SMART_LIST" ]; then
                echo "smart_exists=1"
                echo "smart_count=$(tr -d '\r' < "$Z1_SMART_LIST" | awk 'NF' | wc -l | tr -d ' ')"
            else
                echo "smart_exists=0"
                echo "smart_count=0"
            fi
            ;;
        *) die "usage: smart status" ;;
    esac
}

WL_SITES_RU="yandex.ru ya.ru vk.ru"
WL_SITES_GLOBAL="google.com duckduckgo.com mozilla.org"

wl_probe() {
    out=$(curl -s -o /dev/null -m 6 -w '%{http_code} %{time_total}' "https://$2/" 2>/dev/null)
    code=$(echo "$out" | awk '{ print $1 }')
    case "$code" in
        ""|000) echo "$1|$2|0|0" ;;
        *) echo "$1|$2|1|$(echo "$out" | awk '{ printf "%d", $2 * 1000 }')" ;;
    esac > "$3/$2"
}

cmd_whitelist_check() {
    mkrun
    tmp="$RUN_DIR/whitelist.$$"
    mkdir -p "$tmp" || die "cannot create a temporary folder"
    for h in $WL_SITES_RU; do wl_probe ru "$h" "$tmp" & done
    for h in $WL_SITES_GLOBAL; do wl_probe global "$h" "$tmp" & done
    wait
    engine=off
    engine_running && engine=on
    echo "engine=$engine"
    for h in $WL_SITES_RU $WL_SITES_GLOBAL; do cat "$tmp/$h"; done
    ru_total=$(echo $WL_SITES_RU | wc -w | tr -d ' ')
    gl_total=$(echo $WL_SITES_GLOBAL | wc -w | tr -d ' ')
    ru_ok=$(cat "$tmp"/* | awk -F'|' '$1 == "ru" && $3 == 1 { n++ } END { print n + 0 }')
    gl_ok=$(cat "$tmp"/* | awk -F'|' '$1 == "global" && $3 == 1 { n++ } END { print n + 0 }')
    rm -rf "$tmp"
    if [ "$ru_ok" -eq 0 ] && [ "$gl_ok" -eq 0 ]; then v=no_internet
    elif [ "$ru_ok" -gt 0 ] && [ "$gl_ok" -eq 0 ]; then v=whitelist
    elif [ "$ru_ok" -eq 0 ]; then v=ru_unreachable
    elif [ "$ru_ok" -eq "$ru_total" ] && [ "$gl_ok" -eq "$gl_total" ]; then v=open
    else v=partial
    fi
    echo "verdict=$v"
}

dns_merge_providers

conf_put() {
    f="$MODDIR/config/zapret.conf"
    tmp="$f.migrate.tmp"
    if grep -q "^$1=" "$f" 2>/dev/null; then
        sed "s|^$1=.*|$1=\"$2\"|" "$f" > "$tmp" && mv -f "$tmp" "$f"
    else
        echo "$1=\"$2\"" >> "$f"
    fi
}

cmd_migrate() {
    mkrun
    changed=0
    for d in "$Z2_DIR/presets" /data/adb/zapret-ksu-data/zapret2/presets; do
        if [ -e "$d" ]; then rm -rf "$d"; changed=1; fi
    done
    for f in "$RUN_DIR/presets.version" "$RUN_DIR/doh-providers.merged" "$RUN_DIR/doh-ips.txt" "$RUN_DIR/private-dns.cache" /data/adb/zapret-ksu-data/run/presets.version; do
        if [ -e "$f" ]; then rm -f "$f"; changed=1; fi
    done
    if mconf_has ZAPRET_MIRRORS; then
        mirrors_save "$MIRRORS_ENABLED" "$GH_MIRRORS"
        changed=1
    fi
    for pair in ENGINE:STRATEGY WIFI_ENGINE:WIFI_STRATEGY MOBILE_ENGINE:MOBILE_STRATEGY; do
        ek="${pair%%:*}"; sk="${pair#*:}"
        case "$(conf_get "$sk")" in
            *.txt)
                [ "$(conf_get "$ek")" = nfqws2 ] && conf_put "$ek" nfqws1
                conf_put "$sk" "general (ALT).bat"
                mlog ctl WARN "migrate: $sk was a removed zapret 2 preset; switched to general (ALT).bat"
                changed=1 ;;
        esac
    done
    if ! mconf_has YT_WS; then
        conf_put YT_WS ws-disorder
        changed=1
    fi
    old=$(conf_get DOH_PROVIDERS)
    new=$(doh_normalize "$old")
    if [ "$new" != "$(echo "$old" | tr ',' ' ')" ]; then
        conf_put DOH_PROVIDERS "$(echo "$new" | tr ' ' ',')"
        mlog ctl INFO "migrate: DNS providers set to $new"
        changed=1
    fi
    [ "$changed" = 1 ] && mlog ctl INFO "migration applied: stale zapret 2 presets, old DNS and mirror settings cleaned"
    return 0
}

cmd_strategy_argv() {
    load_conf
    [ "${1:-}" = nfqws2 ] || die "strategy-argv supports nfqws2 only"
    name="${2:-}"
    case "$name" in ""|.*|*/*|*..*) die "invalid strategy name" ;; esac
    [ -f "$Z2_DIR/$name" ] || die "strategy not found: $name"
    bat_args2 "$Z2_DIR/$name" "$Z2_LISTS" "$Z2_DIR/bin" "$Z2_LUA" "$GF_TCP" "$GF_UDP"
}

case "${1:-}" in
    status)        cmd_status ;;
    migrate)       cmd_migrate ;;
    strategy-argv) cmd_strategy_argv "${2:-}" "${3:-}" ;;
    start)         cmd_start ;;
    stop)          cmd_stop ;;
    restart)       halt_all; cmd_start ;;
    auto-loop)     cmd_auto_loop ;;
    auto-ensure)   cmd_auto_ensure ;;
    dump)          cmd_dump ;;
    set)           cmd_set "${2:-}" "${3-}" ;;
    strategies)    cmd_strategies "${2:-}" ;;
    interfaces)    cmd_interfaces ;;
    dns-providers) cmd_dns_providers ;;
    latest-versions) cmd_latest_versions ;;
    installed-versions) cmd_installed_versions ;;
    dns-status)    cmd_dns_status ;;
    dns-job)       cmd_dns_job "$@" ;;
    dns-apply)     cmd_dns_apply "$@" ;;
    dns-fastest)   cmd_dns_fastest "$@" ;;
    dns-custom)    cmd_dns_custom "$@" ;;
    doh-start)     cmd_doh_start ;;
    doh-stop)      cmd_doh_stop ;;
    doh-status)    cmd_doh_status ;;
    doh-watch)     cmd_doh_watch ;;
    tg-start)      cmd_tg_start ;;
    tg-stop)       cmd_tg_stop ;;
    tg-status)     cmd_tg_status ;;
    tg-log)        cmd_tg_log "${2:-80}" ;;
    tg-check)      cmd_tg_check ;;
    apps-list)     cmd_apps_list ;;
    backup-export) cmd_backup_export "$@" ;;
    backup-import) cmd_backup_import "$@" ;;
    ipset)         cmd_ipset "${2:-}" "${3:-}" ;;
    fakes)         cmd_fakes "${2:-}" "${3:-}" "${4:-}" ;;
    app-releases)  cmd_app_releases ;;
    app-start)     cmd_app_start "${2:-}" "${3:-}" "${4:-}" "${5:-}" ;;
    app-fetch-run) cmd_app_fetch_run "${2:-}" "${3:-}" "${4:-}" "${5:-}" ;;
    app-status)    cmd_app_status ;;
    mirrors)       cmd_mirrors "${2:-}" "${3:-}" "${4:-}" ;;
    file)          cmd_file "${2:-}" "${3:-}" "${4:-}" "${5:-}" ;;
    update)        cmd_update "${2:-}" ;;
    update-cancel) cmd_update_cancel ;;
    uninstall)     cmd_uninstall "${2:-}" ;;
    blockcheck)    cmd_blockcheck "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}" ;;
    smart)         cmd_smart "${2:-}" ;;
    whitelist-check) cmd_whitelist_check ;;
    bc-report)     cmd_bc_report ;;
    bc-services)   cmd_bc_services ;;
    lists-services) cmd_lists_services ;;
    lists-service) cmd_lists_service "${2:-}" "${3:-}" ;;
    lists-domain)  cmd_lists_domain "${2:-}" "${3:-}" ;;
    network-clean) network_clean "${2:-manual}" ;;
    tether)        sh "$TETHER" "${2:-status}" ;;
    emergency)     cmd_emergency ;;
    safety-loop)   cmd_safety_loop ;;
    log)           if [ "${2:-}" = clear ]; then cmd_log_clear; else cmd_log "${2:-}"; fi ;;
    snapshot)      cmd_snapshot "${2:-}" ;;
    *)             echo "usage: $0 {status|start|stop|restart|dump|set K V|strategies [E]|update N|log [N]|snapshot [N]}" >&2; exit 2 ;;
esac
