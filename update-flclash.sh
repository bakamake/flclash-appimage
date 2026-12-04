#!/usr/bin/env bash
set -euo pipefail

output_dir=$(cd -- "$(dirname -- "$0")" && pwd)
release=$(curl -fsSL 'https://api.github.com/repos/concord-net/FlClash/releases/latest')
version=$(printf '%s' "$release" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"].removeprefix("v"))')
revision=$(curl -fsSL 'https://api.github.com/repos/bakamake/flclash-appimage/releases?per_page=100' | python3 -c 'import json,re,sys; p=re.compile(r"v"+re.escape(sys.argv[1])+r"-([0-9]+)"); print(max((int(m.group(1)) for x in json.load(sys.stdin) if (m:=p.fullmatch(x["tag_name"]))),default=0)+1)' "$version")
package_version="${version}-${revision}"
work=$(mktemp -d "$output_dir/.flclash-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

curl -fL --retry 3 -o "$work/upstream.AppImage" "https://github.com/concord-net/FlClash/releases/download/v${version}/FlClash-${version}-linux-amd64.AppImage"
curl -fL --retry 3 -o "$work/SHA256SUMS" "https://github.com/concord-net/FlClash/releases/download/v${version}/FlClash-${version}-SHA256SUMS"
python3 - "$work/SHA256SUMS" "$work/upstream.AppImage" "$version" <<'PY'
from pathlib import Path
import hashlib
import sys

checksums, image, version = sys.argv[1:]
name = f'FlClash-{version}-linux-amd64.AppImage'
expected = next(line.split()[0] for line in Path(checksums).read_text().splitlines() if len(line.split()) == 2 and line.split()[1].lstrip('*') == name)
if hashlib.sha256(Path(image).read_bytes()).hexdigest() != expected:
    raise ValueError('upstream checksum mismatch')
PY
curl -fL --retry 3 -o "$work/quick-sharun" 'https://raw.githubusercontent.com/pkgforge-dev/Anylinux-AppImages/main/useful-tools/quick-sharun.sh'
chmod +x "$work/upstream.AppImage" "$work/quick-sharun"
cd "$work"
./upstream.AppImage --appimage-extract >/dev/null
mkdir -p AppDir/lib/flclash
cp -a squashfs-root/. AppDir/lib/flclash/
cp squashfs-root/FlClash.png AppDir/flclash.png
cp squashfs-root/FlClash.png AppDir/.DirIcon

cat > AppDir/flclash.desktop <<'DESKTOP'
[Desktop Entry]
Name=FlClash
GenericName=FlClash
Exec=flclash %u
Icon=flclash
Type=Application
StartupNotify=true
StartupWMClass=com.follow.clash
MimeType=x-scheme-handler/clash;x-scheme-handler/clashmeta;x-scheme-handler/flclash;
Categories=Network;
Keywords=FlClash;Clash;ClashMeta;Proxy;
DESKTOP

cat > AppDir/AppRun <<'RUN'
#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_dir="$here/lib/flclash"
dest="$HOME/.local/lib/flclash"
core_sha=$(sed -n 's/.*"coreSha256"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*/\1/p' "$source_dir/manifest.json")
[ -n "$core_sha" ]
[ "$(sha256sum "$source_dir/FlClashCore" | cut -d' ' -f1)" = "$core_sha" ]

state_ok() {
    [ "$(stat -c '%u:%g' "$dest" 2>/dev/null)" = 0:0 ] || return 1
    [ ! -L "$dest" ] || return 1
    [ -z "$(find "$dest" \( ! -user root -o ! -group root \) -print -quit 2>/dev/null)" ] || return 1
    [ -z "$(find "$dest" ! -type l -perm /022 -print -quit 2>/dev/null)" ] || return 1
    [ -x "$dest/FlClash" ] && [ -x "$dest/FlClashHelperService" ] || return 1
    [ "$(sha256sum "$dest/FlClashCore" 2>/dev/null | cut -d' ' -f1)" = "$core_sha" ] || return 1
    systemctl is-enabled flclash-helper >/dev/null 2>&1 || return 1
    systemctl is-active flclash-helper >/dev/null 2>&1 || return 1
    [ -S /run/flclash/helper.sock ] || return 1
    [ "$(curl --unix-socket /run/flclash/helper.sock -fsS --max-time 3 -H 'x-flclash-helper-protocol: 6' "http://FlClashHelperService/ping?coreSha256=$core_sha" 2>/dev/null)" = "$dest/FlClashHelperService" ] || return 1
}

if ! state_ok; then
    work=$(mktemp -d "${TMPDIR:-/tmp}/flclash-setup.XXXXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    cp -a "$source_dir/." "$work/"
    install_script="$work/setup-flclash-tun.sh"
    cat > "$install_script" <<'SETUP'
#!/bin/sh
set -eu
source_dir=$1
dest=$2
core_sha=$3
rm -rf -- "$dest"
mv -- "$source_dir" "$dest"
chown -R root:root "$dest"
chmod -R go-w "$dest"
[ "$(sha256sum "$dest/FlClashCore" | cut -d' ' -f1)" = "$core_sha" ]
if ! systemctl cat flclash-helper 2>/dev/null | grep -Fq "ExecStart=\"$dest/FlClashHelperService\""; then
    "$dest/FlClashHelperService" install
fi
systemctl restart flclash-helper
systemctl is-enabled flclash-helper >/dev/null
systemctl is-active flclash-helper >/dev/null
SETUP
    chmod +x "$install_script"
    pkexec /bin/sh "$install_script" "$work" "$dest" "$core_sha"
    state_ok
fi

cd "$dest"
unset APPIMAGE APPDIR
export LD_LIBRARY_PATH="$dest/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec ./FlClash "$@"
RUN
chmod +x AppDir/AppRun

APPDIR="$work/AppDir" OUTPATH="$work" OUTNAME="FlClash-${package_version}-x86_64.AppImage" ./quick-sharun --make-appimage
image="FlClash-${package_version}-x86_64.AppImage"
mv -- "$work/$image" "$output_dir/$image"
sha256sum "$output_dir/$image"
printf '打包完成：%s\n' "$output_dir/$image"
