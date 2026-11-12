#!/bin/sh
# Clean installation of Tachyon 1.7.25 with Rust Tachyon Core 0.5.0.
set -eu
umask 077

app_url=https://github.com/Dushnilin/tachyon/releases/download/1.7.25
core_url=https://github.com/Dushnilin/tachyon-core/releases/download/v0.5.0
routing_base=${MOMEN_ROUTING_BASE:-https://raw.githubusercontent.com/Konglomeratovich/momen/main/assets}
marker=/etc/tachyon/momen-clean-1.7.25
lock=/tmp/momen-tachyon-clean.lock
work=
mode=plan
subscription_file=
oxidns_file=
package_dir=

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    printf '%s\n' "Usage: sh $0 [--plan | --prepare | --apply] [--subscription-file PATH] [--oxidns-file PATH] [--package-dir PATH]"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --plan|--prepare|--apply) mode=${1#--} ;;
        --subscription-file)
            [ "$#" -ge 2 ] || fail '--subscription-file needs a path'
            subscription_file=$2
            shift
            ;;
        --oxidns-file)
            [ "$#" -ge 2 ] || fail '--oxidns-file needs a path'
            oxidns_file=$2
            shift
            ;;
        --package-dir)
            [ "$#" -ge 2 ] || fail '--package-dir needs a path'
            package_dir=$2
            shift
            ;;
        --help|-h) usage; exit 0 ;;
        *) fail 'unknown argument' ;;
    esac
    shift
done

[ "$(id -u)" -eq 0 ] || fail 'run as root on OpenWrt'
[ -r /etc/openwrt_release ] || fail 'OpenWrt release information is missing'
# shellcheck source=/dev/null
. /etc/openwrt_release
release=${DISTRIB_RELEASE:-}
if ! printf '%s\n' "$release" | awk -F. '
    /^[0-9]+\.[0-9]+\.[0-9]+$/ {
        if ($1 > 24 || ($1 == 24 && ($2 > 10 || ($2 == 10 && $3 >= 1)))) ok = 1
    }
    END { exit !ok }
'; then
    fail 'requires a stable OpenWrt release >= 24.10.1'
fi

if command -v apk >/dev/null 2>&1; then
    format=apk
elif command -v opkg >/dev/null 2>&1; then
    format=ipk
else
    fail 'apk or opkg is required'
fi

case "${DISTRIB_ARCH:-}" in
    aarch64*) core_arch=aarch64 ;;
    x86_64) core_arch=x86_64 ;;
    arm_arm1176*) core_arch=armv6 ;;
    arm_cortex-a[579]*|arm_cortex-a1[57]*|arm_cortex-a[357][25]*) core_arch=armv7 ;;
    mipsel_*) core_arch=mipsel ;;
    mips_*) core_arch=mips ;;
    riscv64*) core_arch=riscv64 ;;
    *) fail 'no matching pinned Core package for this OpenWrt architecture' ;;
esac

installed() {
    case "$format" in
        apk) grep -Fxq "P:$1" /lib/apk/db/installed ;;
        ipk) opkg status "$1" 2>/dev/null | grep -q '^Status: .* installed$' ;;
    esac
}

for name in podkop luci-app-podkop luci-i18n-podkop-ru forkop luci-app-forkop; do
    if installed "$name"; then fail "legacy package found: $name"; fi
done
for path in /etc/config/podkop /etc/init.d/podkop /etc/config/forkop /etc/init.d/forkop; do
    [ ! -e "$path" ] || fail 'legacy Podkop/Forkop configuration or service found'
done

verify_engine() {
    [ "$(/usr/bin/tachyon-core version 2>/dev/null | sed -n '1p')" = 'tachyon-core 0.5.0' ]
}

if [ -f "$marker" ]; then
    if ! installed tachyon || ! installed tachyon-core || ! verify_engine; then
        fail 'existing Momen install has changed; inspect it before retrying'
    fi
    if [ "$mode" = apply ]; then
        if /etc/init.d/tachyon status >/dev/null 2>&1; then
            printf '%s\n' 'ALREADY_RUNNING=true'
            exit 0
        fi
        fail 'Momen profile already exists; activate it from LuCI after review'
    fi
    printf '%s\n' 'ALREADY_PREPARED=true'
    exit 0
fi

for name in tachyon luci-app-tachyon tachyon-core sing-box; do
    if installed "$name"; then fail 'existing routing installation found; its configuration was preserved'; fi
done
if [ -e /etc/config/tachyon ] || [ -e /usr/bin/tachyon-core ] ||
    [ -e /usr/bin/sing-box ] || [ -L /usr/bin/sing-box ]; then
    fail 'existing Tachyon or sing-box files found'
fi

free_kb() {
    df -Pk "$1" | awk 'END { if ($4 ~ /^[0-9]+$/) print $4; else exit 1 }'
}
overlay_free=$(free_kb /overlay) || fail 'cannot measure free space on /overlay'
tmp_free=$(free_kb /tmp) || fail 'cannot measure free space on /tmp'
[ "$overlay_free" -ge 45056 ] || fail 'at least 44 MiB free on /overlay is required'
[ "$tmp_free" -ge 32768 ] || fail 'at least 32 MiB free in /tmp is required'

if [ "$mode" = plan ]; then
    printf '%s\n' 'PLAN_OK=true' "OPENWRT=$release" "PACKAGE_FORMAT=$format" \
        "CORE_ARCH=$core_arch" "OVERLAY_FREE_KB=$overlay_free" "TMP_FREE_KB=$tmp_free" \
        'TACHYON=1.7.25' 'CORE=0.5.0' 'SECTIONS=DIRECT,main' 'SYSTEM_MUTATED=false'
    exit 0
fi

if [ -z "$subscription_file" ] || [ ! -f "$subscription_file" ]; then
    fail 'provide a private file containing one subscription URL'
fi
read_url() {
    awk '
        { sub(/\r$/, "") }
        NF {
            if (++n != 1 || $0 ~ /[[:space:][:cntrl:]]/) invalid = 1
            url = $0
        }
        END { if (invalid || n != 1) exit 1; print url }
    ' "$1"
}

subscription=$(read_url "$subscription_file") || fail 'expected one subscription URL'
case "$subscription" in
    https://?*) ;;
    http://127.0.0.1:*)
        printf '%s\n' "$subscription" | grep -Eq '^http://127\.0\.0\.1:[0-9]+(/|$)' ||
            fail 'invalid loopback test URL'
        ;;
    *) fail 'subscription URL must use HTTPS (HTTP is permitted only for a local test source)' ;;
esac
oxidns=
if [ -n "$oxidns_file" ]; then
    [ -f "$oxidns_file" ] || fail 'OxiDNS file is missing'
    oxidns=$(read_url "$oxidns_file") || fail 'expected one OxiDNS URL'
    case "$oxidns" in
        https://?*/?*) ;;
        *) fail 'OxiDNS requires a full HTTPS DoH URL including its path' ;;
    esac
fi
if [ -n "$package_dir" ]; then
    package_dir=$(cd "$package_dir" && pwd -P) || fail 'cannot open package directory'
fi

mkdir "$lock" 2>/dev/null || fail 'another installer is running'
cleanup() {
    if [ -n "$work" ]; then rm -rf -- "$work"; fi
    rmdir "$lock" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [ -e /etc/config/tachyon ] || [ -e "$marker" ]; then
    fail 'another process installed Tachyon; run --plan again'
fi
work=$(mktemp -d /tmp/momen-tachyon-clean.XXXXXX)
cd "$work"

case "$routing_base" in
    https://raw.githubusercontent.com/Konglomeratovich/momen/main/assets) ;;
    *)
        printf '%s\n' "$routing_base" | grep -Eq '^http://127\.0\.0\.1:[0-9]+/assets$' ||
            fail 'invalid routing catalog origin'
        ;;
esac
wget -q -T 20 -O presets "$routing_base/tachyon-vpn-presets.lst" ||
    fail 'cannot download VPN preset selection'
awk '
    /^[[:space:]]*(#|$)/ { next }
    /^(discord|meta|twitter|telegram|youtube|openai|spotify)$/ && !seen[$0]++ { print; count++; next }
    { invalid = 1 }
    END { exit invalid || !count }
' presets > vpn-presets || fail 'invalid VPN preset selection'
for catalog in r1.lst tachyon-direct.lst tachyon-vpn.lst; do
    if ! wget -q -T 20 -O "$catalog" "$routing_base/$catalog" ||
        ! grep -Eq '^[^#[:space:]]' "$catalog"; then
        fail "cannot load routing list: $catalog"
    fi
done

cat > checksums <<'SHA256'
5b79007678c51806b1ccfcad4ce808b27dabb1bdf3efdfc99fe161d973fe022c luci-app-tachyon_1.7.25.apk
d41cbb94d5c8496c535b13d29e3d09db8bb73dd452f51e8fa6bed83b78bef13c luci-app-tachyon_1.7.25.ipk
023ef3638e6890b73f1c606128dd280fe00407e2ffaa6dcece29f99509ecf17b luci-i18n-tachyon-ru_1.7.25.apk
1a693782d7496d6bb4597b01e6bc1ac254d59588ed850b3ef8adde1f1aba24e7 luci-i18n-tachyon-ru_1.7.25.ipk
4d9143db2df3425e6343df6f8e5b0fcbafb22d0d8c7cdeebf077bb368b9f9672 tachyon_1.7.25.apk
932bfb33ff051aaf6c941b2429e38831051920e8133a9556385fa073f74220ce tachyon_1.7.25.ipk
4c9f55b5d6566e5cbbda39ad25491116fa924da463159cd76a7002012489786d tachyon-core-aarch64-v0.5.0.apk
8f11857dd00fa1351eb49c692c91a9f7863b4e7f7126772c40e02e196a6fc24c tachyon-core-aarch64-v0.5.0.ipk
8ca317c52f8aa46cf0711a04b52422a165c39e4bd110dfb88c09418670b4ce27 tachyon-core-armv6-v0.5.0.apk
30cbb0b7cee2ab3cad1b91b97a7b156773fcd5abbd83739ea9e0a776a3a4dc0f tachyon-core-armv6-v0.5.0.ipk
01254fe8b3070398e6c6329c2eefee03b9f08810ede0ba960b6ad1be707b72ef tachyon-core-armv7-v0.5.0.apk
4adb622850f4915e94da00278c026b9db767fe3783bb5e901f1db15ac9fa9eca tachyon-core-armv7-v0.5.0.ipk
5452e2fcb3039d556a10fdb66335abb6949686baacaf2e8f952c84ab7b0ffb57 tachyon-core-mips-v0.5.0.apk
5186070c918ec9cb65504472e8cdc3f872deda24cd2e3ab0b172be4ceb10c2ed tachyon-core-mips-v0.5.0.ipk
baaeb13ab6b0f8adf97655a39e0d6f189cfbbd3ae4718ea37ba258ad239f3b90 tachyon-core-mipsel-v0.5.0.apk
8fd0946c20e03a8cec457c2ab0fe1e8c19658d3aefc665e5033e1bc77f3a419f tachyon-core-mipsel-v0.5.0.ipk
d2baa8470124201852e6b41fb193f531067c90c9c041031587da18180e356816 tachyon-core-riscv64-v0.5.0.apk
3d6118f3883ea93e57fa08d994553b16e03b1c8165d40f2cbb779bf79bea3acb tachyon-core-riscv64-v0.5.0.ipk
44c5f7a02ba91ff758291e7f5b375ba3095580d6092b60d423bd819947c5ec0e tachyon-core-x86_64-v0.5.0.apk
66c4ba973b548f811a50a7637b67d8ddd1932535a620e9a036f301180e96fc6c tachyon-core-x86_64-v0.5.0.ipk
SHA256

download_package() {
    base=$1
    filename=$2
    if [ -n "$package_dir" ]; then
        cp "$package_dir/$filename" "$filename" || fail "missing local package: $filename"
    elif ! wget -q -T 20 -O "$filename" "$base/$filename"; then
        fail "download failed: $filename (use --package-dir with verified release files)"
    fi
    awk -v filename="$filename" '$2 == filename { print $1 "  " $2; n++ } END { exit n != 1 }' checksums > selected ||
        fail "missing pinned hash: $filename"
    sha256sum -c selected || fail "checksum mismatch: $filename"
}

backend=tachyon_1.7.25.$format
luci=luci-app-tachyon_1.7.25.$format
ru=luci-i18n-tachyon-ru_1.7.25.$format
core=tachyon-core-$core_arch-v0.5.0.$format
download_package "$app_url" "$backend"
download_package "$app_url" "$luci"
download_package "$app_url" "$ru"
download_package "$core_url" "$core"

set -- "$work/$backend" "$work/$luci" "$work/$ru" "$work/$core"
case "$format" in
    apk)
        apk update || fail 'APK index refresh failed'
        apk --simulate add --allow-untrusted "$@" || fail 'APK dependency check failed'
        apk add --allow-untrusted "$@" || fail 'APK installation failed'
        ;;
    ipk)
        mkdir -p /var/lock
        opkg update || fail 'OPKG index refresh failed'
        opkg --noaction install "$@" || fail 'OPKG dependency check failed'
        opkg install "$@" || fail 'OPKG installation failed'
        ;;
esac
verify_engine || fail 'the installed executable is not Tachyon Core 0.5.0'

uci -q batch <<UCI
set tachyon.settings.engine=tachyon-core
set tachyon.settings.enabled=0
set tachyon.settings.proxy_mode=tproxy
set tachyon.settings.dns_type=doh
set tachyon.settings.dns_upstream_mode=sequential
delete tachyon.settings.dns_server
delete tachyon.settings.bootstrap_dns_server
add_list tachyon.settings.bootstrap_dns_server=8.8.8.8
set tachyon.DIRECT=section
set tachyon.DIRECT.enabled=1
set tachyon.DIRECT.action=bypass
add_list tachyon.DIRECT.domain_ip_lists=$routing_base/r1.lst
add_list tachyon.DIRECT.domain_ip_lists=$routing_base/tachyon-direct.lst
set tachyon.main=section
set tachyon.main.enabled=1
set tachyon.main.action=connection
add_list tachyon.main.outbound_source_refs=src_main
add_list tachyon.main.domain_ip_lists=$routing_base/tachyon-vpn.lst
set tachyon.src_main=outbound_source
set tachyon.src_main.enabled=1
set tachyon.src_main.source_type=subscription
UCI
if [ -n "$oxidns" ]; then
    uci -q add_list "tachyon.settings.dns_server=$oxidns" || fail 'cannot set private DoH'
fi
unset oxidns
uci -q add_list 'tachyon.settings.dns_server=https://dns.google/dns-query' ||
    fail 'cannot set Google DoH'
uci -q add_list 'tachyon.settings.dns_server=https://common.dot.dns.yandex.net/dns-query' ||
    fail 'cannot set Yandex DoH'
uci -q set "tachyon.src_main.url=$subscription" || fail 'cannot set subscription source'
unset subscription
while IFS= read -r list; do
    uci -q add_list "tachyon.main.community_lists=$list" || fail 'cannot set proxy list'
done < vpn-presets
uci -q commit tachyon || fail 'cannot commit profile'
chmod 0600 /etc/config/tachyon

timeout 30 tachyon config_validate /etc/config/tachyon > "$work/validation.log" 2>&1 ||
    fail 'Tachyon rejected the profile'
generator=/usr/lib/tachyon/tachyon_core/generator.uc
[ -f "$generator" ] || generator=/usr/lib/tachyon_core/generator.uc
[ -f "$generator" ] || fail 'Tachyon generator is missing'
lib=${generator%/tachyon_core/generator.uc}
cache="$lib/subscription/cache.uc"
[ -f "$cache" ] || fail 'Tachyon subscription loader is missing'
timeout 15 ucode -L "$lib" "$cache" ensure-runtime-dirs > "$work/subscription.log" 2>&1 ||
    fail 'could not prepare subscription storage'
timeout 100 ucode -L "$lib" "$cache" update-request 1 main 1 > "$work/subscription.result" 2>> "$work/subscription.log" ||
    fail 'subscription could not be loaded'
awk '$1 == 1 || $3 == 1 { ok = 1 } END { exit !ok }' "$work/subscription.result" ||
    fail 'subscription yielded no usable nodes'
timeout 100 ucode -L "$lib" "$generator" generate-config "$work/generated.json" 127.0.0.1 0 1 '[]' '[]' \
    > "$work/generate.log" 2>&1 || fail 'could not generate a usable Core configuration'
timeout 35 /usr/bin/tachyon-core check -c "$work/generated.json" > "$work/core.log" 2>&1 ||
    fail 'Core rejected the generated configuration'
mkdir -p /etc/tachyon
: > "$marker"
printf '%s\n' 'PROFILE_PREPARED=true'

[ "$mode" = apply ] || exit 0
uci -q set tachyon.settings.enabled=1
uci -q commit tachyon
if ! /etc/init.d/tachyon enable || ! timeout 90 /etc/init.d/tachyon start ||
   ! timeout 10 /etc/init.d/tachyon status ||
   ! timeout 10 /etc/init.d/tachyon-core status ||
   ! timeout 8 nslookup example.org 127.0.0.1 >/dev/null 2>&1; then
    uci -q set tachyon.settings.enabled=0
    uci -q commit tachyon
    /etc/init.d/tachyon disable || true
    timeout 30 /etc/init.d/tachyon stop || true
    fail 'activation failed; review the prepared profile in LuCI'
fi
printf '%s\n' 'INSTALL_OK=true'
