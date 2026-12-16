#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    printf 'Usage: %s VERSION DIST_DIR\n' "$0" >&2
    exit 2
fi

version=$1
dist_dir=$(CDPATH='' cd -- "$2" && pwd)
out_dir=${APT_OUT_DIR:-$dist_dir/apt-repo}
: "${APT_GPG_PRIVATE_KEY:?需要设置 APT_GPG_PRIVATE_KEY}"

gnupg_home=$(mktemp -d)
chmod 700 "$gnupg_home"
pass_file="$gnupg_home/passphrase"
trap 'rm -rf -- "$gnupg_home"' EXIT

printf '%s' "${APT_GPG_PASSPHRASE:-}" >"$pass_file"
chmod 600 "$pass_file"

GNUPGHOME=$gnupg_home gpg --batch --import <<EOF
$APT_GPG_PRIVATE_KEY
EOF

key_id=$(GNUPGHOME=$gnupg_home gpg --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')
if [ -z "$key_id" ]; then
    printf '未找到可用的 GPG 私钥指纹。\n' >&2
    exit 1
fi

rm -rf -- "$out_dir"
mkdir -p "$out_dir"
: >"$out_dir/.nojekyll"

GNUPGHOME=$gnupg_home gpg --armor --export "$key_id" >"$out_dir/microsoft-ime-fcitx5.asc"

for pair in "22.04:jammy" "24.04:noble"; do
    ubuntu=${pair%%:*}
    codename=${pair#*:}
    deb="$dist_dir/microsoft-ime-fcitx5_${version}_ubuntu${ubuntu}_amd64.deb"
    if [ ! -f "$deb" ]; then
        printf '缺少安装包：%s\n' "$deb" >&2
        exit 1
    fi

    pool_dir="$out_dir/pool/$codename/main"
    bin_dir="$out_dir/dists/$codename/main/binary-amd64"
    dist_root="$out_dir/dists/$codename"
    mkdir -p "$pool_dir" "$bin_dir"
    cp "$deb" "$pool_dir/"

    (
        cd "$out_dir"
        dpkg-scanpackages --multiversion "pool/$codename/main" >"dists/$codename/main/binary-amd64/Packages"
    )
    gzip -9 -n -c "$bin_dir/Packages" >"$bin_dir/Packages.gz"

    apt-ftparchive \
        -o "APT::FTPArchive::Release::Origin=Microsoft IME Fcitx5" \
        -o "APT::FTPArchive::Release::Label=Microsoft IME Fcitx5" \
        -o "APT::FTPArchive::Release::Suite=$codename" \
        -o "APT::FTPArchive::Release::Codename=$codename" \
        -o "APT::FTPArchive::Release::Architectures=amd64" \
        -o "APT::FTPArchive::Release::Components=main" \
        release "$dist_root" >"$dist_root/Release"

    GNUPGHOME=$gnupg_home gpg --batch --yes --pinentry-mode loopback \
        --passphrase-file "$pass_file" --local-user "$key_id" \
        --armor --detach-sign -o "$dist_root/Release.gpg" "$dist_root/Release"

    GNUPGHOME=$gnupg_home gpg --batch --yes --pinentry-mode loopback \
        --passphrase-file "$pass_file" --local-user "$key_id" \
        --clearsign -o "$dist_root/InRelease" "$dist_root/Release"
done

cat >"$out_dir/index.html" <<'HTML'
<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<title>微软中文输入法 Fcitx5 APT 软件源</title>
<p>当前 APT 软件源提供 Ubuntu 22.04 (jammy) 与 Ubuntu 24.04 (noble) amd64 软件包（最新正式版）。</p>
<p>公钥：<a href="./microsoft-ime-fcitx5.asc">microsoft-ime-fcitx5.asc</a></p>
</html>
HTML
