#!/usr/bin/env bash
# install.sh — BrightGauge の GNOME 拡張機能を、自分のユーザーにインストールする
# GNOME のバージョンを見て、GNOME 42–44 用か 45 以降用かを自動で選ぶ。sudo は使わない。
set -euo pipefail

UUID="brightgauge@local"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${HOME}/.local/share/gnome-shell/extensions/${UUID}"

if ! command -v gnome-shell >/dev/null 2>&1; then
  echo "GNOME Shell が見つかりません。Ubuntu のふつうのデスクトップ（GNOME）で実行してください。" >&2
  exit 1
fi

MAJOR="$(gnome-shell --version | grep -oE '[0-9]+' | head -n1)"
echo "GNOME ${MAJOR} を検出しました。"

mkdir -p "${DEST}"
rm -f "${DEST}/extension.js" "${DEST}/core.js" "${DEST}/metadata.json" "${DEST}/stylesheet.css"
cp "${SRC}/stylesheet.css" "${DEST}/stylesheet.css"

if [ "${MAJOR}" -ge 45 ]; then
  cp "${SRC}/extension-gnome45.js" "${DEST}/extension.js"
  { cat "${SRC}/core.js"; printf '\nexport {BrightCore, buildIndicator};\n'; } > "${DEST}/core.js"
  SHELL_VERSIONS='"45", "46", "47", "48"'
else
  cp "${SRC}/extension-gnome42.js" "${DEST}/extension.js"
  cp "${SRC}/core.js" "${DEST}/core.js"
  SHELL_VERSIONS='"42", "43", "44"'
fi

cat > "${DEST}/metadata.json" <<EOF
{
  "uuid": "${UUID}",
  "name": "BrightGauge",
  "description": "外付けモニター（DDC/CI）と内蔵画面の明るさを、上部バーのホイールとスライダーで変える",
  "shell-version": [${SHELL_VERSIONS}],
  "version": 1
}
EOF

echo "インストールしました: ${DEST}"

if ! command -v ddcutil >/dev/null 2>&1; then
  echo "注意: ddcutil が入っていません。外付けモニターを操作するには、セットアップ手順の 1〜3 を先に行ってください。"
fi

if gnome-extensions enable "${UUID}" 2>/dev/null; then
  echo "有効にしました。上部バーに出てこない場合は、いったんログアウトしてログインし直してください。"
else
  echo "次に、いったんログアウトしてログインし直し、そのあと次のコマンドで有効にしてください:"
  echo "  gnome-extensions enable ${UUID}"
fi
