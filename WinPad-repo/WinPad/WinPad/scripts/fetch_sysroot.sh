#!/bin/bash
# Downloads the prebuilt QEMU sysroot (artifact "Sysroot-ios-arm64") from UTM's GitHub Actions.
# GitHub requires a token to download artifacts, even from public repos:
# create one at https://github.com/settings/tokens (classic, no scopes needed) and set GITHUB_TOKEN.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -d sysroot-iOS-arm64/Frameworks ]; then
    echo "sysroot-iOS-arm64 already present (cache)"
    exit 0
fi
if [ -z "${GITHUB_TOKEN:-}" ]; then
    echo "ОШИБКА: переменная GITHUB_TOKEN не задана." >&2
    echo "Codemagic → приложение → Environment variables: GITHUB_TOKEN, группа github, Secret." >&2
    exit 1
fi

API="https://api.github.com/repos/utmapp/UTM/actions/artifacts?name=Sysroot-ios-arm64&per_page=100"
RESP="$(curl -sSL -w '\n%{http_code}' -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$API")"
CODE="$(echo "$RESP" | tail -n1)"
BODY="$(echo "$RESP" | sed '$d')"
if [ "$CODE" != "200" ]; then
    echo "ОШИБКА: GitHub API ответил $CODE: $(echo "$BODY" | head -c 300)" >&2
    echo "Проверьте, что токен правильный и не истёк." >&2
    exit 1
fi
URL="$(echo "$BODY" | python3 -c 'import json,sys
a=[x for x in json.load(sys.stdin).get("artifacts",[]) if not x.get("expired")]
print(a[0]["archive_download_url"] if a else "")')"
if [ -z "$URL" ]; then
    echo "ОШИБКА: в utmapp/UTM нет действующего артефакта Sysroot-ios-arm64 (старые удаляются через 90 дней)." >&2
    echo "Задайте BUILD_QEMU_FROM_SOURCE=true, чтобы собрать QEMU самим." >&2
    exit 2
fi
echo "Downloading $URL"
TMP="$(mktemp -d)"
curl -fSL --retry 3 -H "Authorization: Bearer $GITHUB_TOKEN" -o "$TMP/sysroot.zip" "$URL"
unzip -q -o "$TMP/sysroot.zip" -d "$TMP"
ls -la "$TMP"
tar -xzf "$TMP"/sysroot*.tgz -C .
rm -rf "$TMP"
test -d sysroot-iOS-arm64/Frameworks || { echo "ОШИБКА: в архиве нет sysroot-iOS-arm64" >&2; ls; exit 3; }
echo "Done: $(pwd)/sysroot-iOS-arm64"
