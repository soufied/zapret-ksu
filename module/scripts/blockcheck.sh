#!/system/bin/sh
MODDIR="${0%/*}/.."
export MLOG_ECHO=0
. "$MODDIR/scripts/common.sh"

CTL="$MODDIR/scripts/zapret-ctl.sh"
Z1_DIR="$MODDIR/zapret1"
Z2_DIR="$MODDIR/zapret2"
BC_STATE="$RUN_DIR/blockcheck.state"
BC_RESULTS="$RUN_DIR/blockcheck.results"
BC_RAW="$RUN_DIR/blockcheck.raw"
BC_LOG="$RUN_DIR/blockcheck.log"
BC_PROBE="$RUN_DIR/bc-probe"
BC_PRESETS="$RUN_DIR/bc-presets.list"
BC_TARGETS="$RUN_DIR/bc-targets.list"
MAIN_LOG="$LOG"
TIMEOUT=4
CONN_TIMEOUT=2
PARALLEL=8
DEFAULT_SERVICES="youtube discord google cloudflare publicdns"
DNS_OR_CERT='Could not resolve host|certificate|SSL certificate problem|self[- ]?signed|certificate verify failed|unable to get local issuer certificate'
UNSUP_STD='option[[:space:]]+[^[:space:]]+[[:space:]]+is[[:space:]]+unknown|does not support|not supported|protocol[[:space:]]+.+[[:space:]]+not[[:space:]]+supported|unsupported protocol|TLS.*not supported|Unrecognized option|Unknown option|unsupported option|unsupported feature|schannel|protocol version|no protocols available'
STARTED="$(date +%s)"

mkrun
: > "$BC_LOG"
LOG="$BC_LOG"
export ZAPRET_LOG="$BC_LOG"

bc_log() { mlog blockcheck "$1" "$2"; }
main_log() {
    _keep="$LOG"
    LOG="$MAIN_LOG"
    mlog blockcheck "$1" "$2"
    LOG="$_keep"
}

write_state() {
    mkrun
    {
        echo "engine=$ENGINE_BC"
        echo "state=$1"
        echo "step=$2"
        echo "done=$3"
        echo "total=$4"
        echo "message=$5"
        echo "was_active=$6"
        echo "dns="
        echo "started=$STARTED"
        echo "updated=$(date +%s)"
    } > "$BC_STATE.tmp" && mv -f "$BC_STATE.tmp" "$BC_STATE"
}

fail_run() {
    bc_log ERROR "$1"
    main_log ERROR "Blockcheck failed: $1"
    write_state error "" 0 0 "$1" 0
    exit 1
}

ENGINE_BC=""

pick_curl() {
    CURL=$(command -v curl 2>/dev/null)
    for c in /data/data/com.termux/files/usr/bin/curl /system/xbin/curl /data/adb/ksu/bin/curl /data/adb/magisk/curl; do
        [ -x "$c" ] || continue
        if "$c" -V 2>/dev/null | grep -q HTTP3; then
            CURL="$c"
            bc_log INFO "using $c: it has HTTP/3"
            return 0
        fi
    done
    return 0
}

variant_args() {
    case "$1" in
        http) VARGS="--http1.1" ;;
        t12) VARGS="--tlsv1.2 --tls-max 1.2" ;;
        t13) VARGS="--tlsv1.3 --tls-max 1.3" ;;
        q) VARGS="--http3-only" ;;
    esac
}

curl_verdict() {
    variant_args "$1"
    ef="$BC_PROBE/$2.$1.err"
    of="$BC_PROBE/$2.$1.out"
    if [ "$CURL_NOPROXY" = 1 ]; then
        "$CURL" -q --noproxy '*' -I -s -m "$TIMEOUT" --connect-timeout "$CONN_TIMEOUT" -o /dev/null -w '%{time_total}' --show-error $VARGS "$3" >"$of" 2>"$ef"
    else
        "$CURL" -I -s -m "$TIMEOUT" --connect-timeout "$CONN_TIMEOUT" -o /dev/null -w '%{time_total}' --show-error $VARGS "$3" >"$of" 2>"$ef"
    fi
    rc=$?
    if grep -qiE "$DNS_OR_CERT" "$ef"; then
        verdict_code=SSL
    elif grep -qiE "$UNSUP_STD" "$ef"; then
        verdict_code=UNSUP
    elif [ "$rc" = 0 ]; then
        verdict_code=OK
    else
        verdict_code=ERR
    fi
    ms=""
    if [ "$verdict_code" = OK ]; then
        ms=$(awk -v t="$(tr -d ' \r\n' < "$of")" 'BEGIN { printf "%d", t * 1000 + 0.5 }')
    fi
    rm -f "$ef" "$of"
    VERDICT="$verdict_code"
    VMS="$ms"
}

ping_result() {
    command -v ping >/dev/null 2>&1 || { echo Timeout; return 0; }
    out=$(ping -c 1 -W 1 "$1" 2>/dev/null)
    if [ $? != 0 ]; then echo Timeout; return 0; fi
    t=$(echo "$out" | sed -n 's/.*time[=<][[:space:]]*\([0-9][0-9.]*\)[[:space:]]*ms.*/\1/p' | head -n 1)
    if [ -z "$t" ]; then echo 0; return 0; fi
    awk -v t="$t" 'BEGIN { printf "%d", t + 0.5 }'
}

probe_target() {
    idx="$1"; grp="$2"; name="$3"; url="$4"; phost="$5"
    http=-; t12=-; t13=-; q=-; resp=""
    if [ -n "$url" ]; then
        for v in http t12 t13 q; do
            curl_verdict "$v" "$idx" "$url"
            case "$v" in
                http) http="$VERDICT" ;;
                t12) t12="$VERDICT" ;;
                t13) t13="$VERDICT" ;;
                q) q="$VERDICT" ;;
            esac
            if [ -z "$resp" ] && [ "$VERDICT" = OK ]; then resp="$VMS"; fi
        done
    fi
    pg=$(ping_result "$phost")
    echo "$grp|$name|$http|$t12|$t13|$q|$resp|$pg" > "$BC_PROBE/r$idx"
}

measure() {
    rm -rf "$BC_PROBE"
    mkdir -p "$BC_PROBE"
    n=0
    while IFS='|' read -r grp name url phost; do
        [ -n "$name" ] || continue
        n=$((n + 1))
        probe_target "$n" "$grp" "$name" "$url" "$phost" &
        if [ $((n % PARALLEL)) = 0 ]; then wait; fi
    done < "$BC_TARGETS"
    wait
}

write_results() {
    sort -s -t'|' -k2,2nr -k10,10nr "$BC_RAW" > "$BC_RESULTS.tmp" 2>/dev/null && mv -f "$BC_RESULTS.tmp" "$BC_RESULTS"
}

record() {
    if [ -n "$2" ]; then
        printf '%s|0|0|n/a|n/a|n/a|n/a|0|%s|0|0|\n' "$1" "$2" >> "$BC_RAW"
    else
        cat "$BC_PROBE"/r* 2>/dev/null | awk -F'|' -v preset="$1" '
            function cell(c) {
                if (urls == 0 || tried[c] == 0) return "n/a"
                return okc[c] "/" urls
            }
            {
                total++
                if ($8 ~ /^[0-9]+$/) pingok++
                if ($7 ~ /^[0-9]+$/) { rsum += $7; rn++ }
                if ($3 != "-") urls++
                names = names (names == "" ? "" : ",") $2
                for (c = 3; c <= 6; c++) {
                    v = $c
                    if (v == "-") continue
                    checks++
                    if (v == "OK") { ok++; okc[c]++ }
                    if (v != "UNSUP") tried[c]++
                }
            }
            END {
                avg = rn > 0 ? int(rsum / rn + 0.5) : 0
                printf "%s|%d|%d|%s|%s|%s|%s|%d||%d|%d|%s\n", preset, ok, checks, cell(3), cell(4), cell(5), cell(6), avg, pingok, total, names
            }
        ' >> "$BC_RAW"
    fi
    write_results
}

engine_up() {
    n=0
    while [ "$n" -lt 8 ]; do
        sh "$CTL" status 2>/dev/null | grep -q '^nfqws_running=1' && return 0
        sleep 1
        n=$((n + 1))
    done
    return 1
}

engine_status() {
    sh "$CTL" status 2>/dev/null | grep -E '^(nfqws_running|firewall_active|active_strategy)=' | tr '\n' ' '
}

restore_all() {
    sh "$CTL" network-clean "blockcheck finished" >>"$LOG" 2>&1
}

pick_curl
[ -n "$CURL" ] || fail_run "curl is not installed; install curl to use Blockcheck"

rm -f "$BC_RAW" "$BC_RESULTS"

[ "${1:-}" = run ] && shift
SPEC="${1:-15}"
NAMES=""
LIMIT=0
case "$SPEC" in
    all|'') ;;
    *[!0-9]*) NAMES="$SPEC" ;;
    *) LIMIT="$SPEC" ;;
esac
ENGINE_OPT="${2:-}"
SERVICES_OPT="${3:-}"

case "$ENGINE_OPT" in ""|nfqws1|nfqws2) ;; *) fail_run "engine must be nfqws1 or nfqws2" ;; esac

ENGINE_NOW=$(sh "$CTL" dump | sed -n 's/^ENGINE=//p')
[ -n "$ENGINE_OPT" ] && ENGINE_NOW="$ENGINE_OPT"
case "$ENGINE_NOW" in
    nfqws1) STRAT_DIR="$Z1_DIR" ;;
    nfqws2) STRAT_DIR="$Z2_DIR" ;;
    *) fail_run "unknown ENGINE '$ENGINE_NOW'" ;;
esac
ENGINE_BC="$ENGINE_NOW"
CURL_NOPROXY=0
if [ "$ENGINE_NOW" = nfqws2 ]; then CURL_NOPROXY=1; fi

: > "$BC_PRESETS"
count=0
for f in "$STRAT_DIR"/*.bat; do
    [ -f "$f" ] || continue
    if [ -n "$NAMES" ]; then
        case ",$NAMES," in *",${f##*/},"*) ;; *) continue ;; esac
    fi
    if [ "$LIMIT" -gt 0 ] && [ "$count" -ge "$LIMIT" ]; then break; fi
    printf '%s\n' "${f##*/}" >> "$BC_PRESETS"
    count=$((count + 1))
done
[ "$count" -gt 0 ] || fail_run "no $ENGINE_NOW strategies installed; run Update components first"

SERVICES_LIST="${SERVICES_OPT:-$DEFAULT_SERVICES}"
SERVICES_CSV=$(echo "$SERVICES_LIST" | tr ' ' ',')
for k in $(echo "$SERVICES_CSV" | tr ',' ' '); do
    bc_targets | awk -F'|' -v k="$k" '$1 == k { found = 1 } END { exit !found }' || fail_run "unknown service: $k (see config/blockcheck-targets.txt)"
done
bc_targets | awk -F'|' -v keys=",$SERVICES_CSV," 'index(keys, "," $1 ",") { print $1 "|" $3 "|" $4 "|" $5 }' > "$BC_TARGETS"
[ -s "$BC_TARGETS" ] || fail_run "no targets for the selected services"
TARGET_COUNT=$(grep -c . "$BC_TARGETS")
TOTAL=$((count + 2))
WAS_ACTIVE="${ZAPRET_BC_RESTORE:-0}"

bc_log INFO "run started $(date '+%Y-%m-%d %H:%M:%S'), engine $ENGINE_NOW, $count presets, $TARGET_COUNT targets"
bc_log INFO "services: $SERVICES_CSV"
bc_log INFO "curl: $("$CURL" --version 2>/dev/null | head -n 1)"
if "$CURL" -V 2>/dev/null | grep -q HTTP3; then
    bc_log INFO "QUIC is tested with this curl"
else
    bc_log WARN "QUIC is not tested: no curl with HTTP/3 was found; QUIC checks report UNSUP"
fi
bc_log INFO "verdicts: OK, ERR, SSL (DNS or certificate), UNSUP (unsupported by curl or TLS build)"
main_log INFO "Blockcheck started: $count presets, log in the Blockcheck tab"

trap restore_all EXIT
trap 'exit 130' INT TERM

write_state running "starting" 0 "$TOTAL" "starting Blockcheck" "$WAS_ACTIVE"
sh "$CTL" stop >/dev/null 2>&1

done_n=0
while IFS= read -r preset; do
    [ -n "$preset" ] || continue
    done_n=$((done_n + 1))
    write_state running "$preset" "$done_n" "$TOTAL" "testing $preset" "$WAS_ACTIVE"
    bc_log INFO "--- $preset ($done_n/$TOTAL)"
    if ! ZAPRET_OVERRIDE_ENGINE="$ENGINE_NOW" ZAPRET_IGNORE_PROFILE=1 ZAPRET_OVERRIDE_STRATEGY="$preset" sh "$CTL" start >>"$LOG" 2>&1 || ! engine_up; then
        bc_log WARN "$preset: engine did not come up ($(engine_status))"
        record "$preset" "engine did not start"
        sh "$CTL" stop >/dev/null 2>&1
        continue
    fi
    bc_log INFO "$preset: $(engine_status)"
    measure
    record "$preset" ""
    bc_log INFO "$preset: $(tail -n 1 "$BC_RAW")"
    sh "$CTL" stop >/dev/null 2>&1
done < "$BC_PRESETS"

sh "$CTL" stop >/dev/null 2>&1
restore_all

if [ "$WAS_ACTIVE" = 1 ]; then
    bc_log INFO "restoring the firewall that was running before the test"
    sh "$CTL" start >>"$LOG" 2>&1
fi

best=$(awk -F'|' '$9 == "" {print $1; exit}' "$BC_RESULTS" 2>/dev/null)
bc_log INFO "results (name|ok|checks|http|tls12|tls13|quic|avg_ms|note|ping_ok|ping_total|domains):"
while IFS= read -r l; do bc_log INFO "  $l"; done < "$BC_RESULTS"
bc_log INFO "finished in $(( $(date +%s) - STARTED )) s; best preset: ${best:-none}"
write_state done "" "$TOTAL" "$TOTAL" "finished; best: ${best:-none}" "$WAS_ACTIVE"
main_log INFO "Blockcheck finished; best preset: ${best:-none}"
