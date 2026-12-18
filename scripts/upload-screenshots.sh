#!/bin/sh
# Replaces one App Store version's screenshots with the PNGs in a directory, as
# scripts/screenshots.sh names them: NN-name.png in order, the NN-messages-*
# ones for the iMessage app and the rest for the iPhone. Finds or makes the
# version the way submit-release.sh does, and writes nothing but screenshots.
#
#   scripts/upload-screenshots.sh 1.1.0 build/screenshots
#   scripts/upload-screenshots.sh --dry-run 1.1.0 build/screenshots   reads only
#
# The display type of each set is the one the version already has, which a new
# version copies from the one before; a version with none gets APP_IPHONE_67
# and IMESSAGE_APP_IPHONE_67, which take 1320x2868. Reads ASC_APP_ID and
# whatever scripts/asc.sh needs for the key.
set -eu
cd "$(dirname "$0")/.."

APP=${ASC_APP_ID:-6809843834}
DRY=no
if [ "${1:-}" = --dry-run ]; then DRY=yes; shift; fi
VERSION=${1:?usage: upload-screenshots.sh [--dry-run] VERSION DIR}
DIR=${2:?usage: upload-screenshots.sh [--dry-run] VERSION DIR}

asc() { scripts/asc.sh "$@"; }
write() {
    if [ "$DRY" = yes ]; then printf 'would %s %s\n' "$1" "$2" >&2; printf '{"data":{"id":"DRY-RUN"}}\n'; return 0; fi
    asc "$@"
}
md5() { if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | cut -d' ' -f1; else md5 -q "$1"; fi; }

iphone=$(ls "$DIR"/[0-9][0-9]-*.png 2>/dev/null | grep -v -- '-messages-' || true)
imessage=$(ls "$DIR"/[0-9][0-9]-messages-*.png 2>/dev/null || true)
[ -n "$iphone" ] || { echo "no NN-*.png screenshots in $DIR" >&2; exit 1; }

# --- The version, found or made ----------------------------------------------
versions=$(asc GET "/v1/apps/$APP/appStoreVersions?limit=200&fields[appStoreVersions]=versionString,appVersionState,copyright")
vid=$(printf '%s' "$versions" | jq -r --arg v "$VERSION" '.data[] | select(.attributes.versionString == $v) | .id' | head -1)
if [ -n "$vid" ]; then
    vstate=$(printf '%s' "$versions" | jq -r --arg i "$vid" '.data[] | select(.id == $i) | .attributes.appVersionState')
    case "$vstate" in
        PREPARE_FOR_SUBMISSION|DEVELOPER_REJECTED|REJECTED|METADATA_REJECTED|INVALID_BINARY) ;;
        *) echo "refusing: version $VERSION is $vstate, whose screenshots cannot change" >&2; exit 2 ;;
    esac
    echo "version $VERSION ($vstate): $vid"
else
    copyright=$(printf '%s' "$versions" | jq -r '[.data[].attributes.copyright | select(. != null)][0] // empty')
    body=$(jq -nc --arg v "$VERSION" --arg app "$APP" --arg c "$copyright" \
        '{data:{type:"appStoreVersions",
                attributes:({platform:"IOS",versionString:$v,releaseType:"MANUAL"}
                            + (if $c == "" then {} else {copyright:$c} end)),
                relationships:{app:{data:{type:"apps",id:$app}}}}}')
    vid=$(write POST /v1/appStoreVersions "$body" | jq -r '.data.id')
    echo "created version $VERSION: $vid"
    [ "$DRY" = no ] || { echo "dry run: stopping before a version that does not exist yet"; exit 0; }
fi

locs=$(asc GET "/v1/appStoreVersions/$vid/appStoreVersionLocalizations?fields[appStoreVersionLocalizations]=locale")
lid=$(printf '%s' "$locs" | jq -r '.data[] | select(.attributes.locale == "en-US") | .id' | head -1)
if [ -z "$lid" ]; then
    lid=$(write POST /v1/appStoreVersionLocalizations "$(jq -nc --arg v "$vid" \
        '{data:{type:"appStoreVersionLocalizations",attributes:{locale:"en-US"},
                relationships:{appStoreVersion:{data:{type:"appStoreVersions",id:$v}}}}}')" | jq -r '.data.id')
    echo "created the en-US localization: $lid"
fi

sets=$(asc GET "/v1/appStoreVersionLocalizations/$lid/appScreenshotSets?limit=50&fields[appScreenshotSets]=screenshotDisplayType")
echo "screenshot sets on $VERSION en-US:"
printf '%s' "$sets" | jq -r '.data[] | "  \(.attributes.screenshotDisplayType)  \(.id)"'

# The set for a display type pattern: the version's own, else a new one.
set_for() {
    pattern=$1 fallback=$2
    sid=$(printf '%s' "$sets" | jq -r --arg p "$pattern" \
        '[.data[] | select(.attributes.screenshotDisplayType | test($p))] | sort_by(.attributes.screenshotDisplayType) | last | .id // empty')
    if [ -z "$sid" ]; then
        sid=$(write POST /v1/appScreenshotSets "$(jq -nc --arg t "$fallback" --arg l "$lid" \
            '{data:{type:"appScreenshotSets",attributes:{screenshotDisplayType:$t},
                    relationships:{appStoreVersionLocalization:{data:{type:"appStoreVersionLocalizations",id:$l}}}}}')" | jq -r '.data.id')
        echo "created set $fallback: $sid" >&2
    fi
    printf '%s\n' "$sid"
}

# Every screenshot in the set goes, then the files arrive in name order.
replace() {
    sid=$1; shift
    old=$(asc GET "/v1/appScreenshotSets/$sid/appScreenshots?limit=50&fields[appScreenshots]=fileName" | jq -r '.data[].id')
    for id in $old; do write DELETE "/v1/appScreenshots/$id" >/dev/null; echo "  removed $id"; done
    ids=
    for f in "$@"; do
        name=$(basename "$f"); size=$(wc -c < "$f" | tr -d ' ')
        r=$(write POST /v1/appScreenshots "$(jq -nc --arg n "$name" --argjson s "$size" --arg set "$sid" \
            '{data:{type:"appScreenshots",attributes:{fileName:$n,fileSize:$s},
                    relationships:{appScreenshotSet:{data:{type:"appScreenshotSets",id:$set}}}}}')")
        id=$(printf '%s' "$r" | jq -r '.data.id')
        if [ "$DRY" = no ]; then
            printf '%s' "$r" | jq -c '.data.attributes.uploadOperations[]' | while read -r op; do
                method=$(printf '%s' "$op" | jq -r '.method'); url=$(printf '%s' "$op" | jq -r '.url')
                offset=$(printf '%s' "$op" | jq -r '.offset'); length=$(printf '%s' "$op" | jq -r '.length')
                set -- -sS -f -X "$method"
                for h in $(printf '%s' "$op" | jq -r '.requestHeaders[] | "\(.name):\(.value)" | @base64'); do
                    set -- "$@" -H "$(printf '%s' "$h" | base64 --decode)"
                done
                tail -c +"$((offset + 1))" "$f" | head -c "$length" | curl "$@" --data-binary @- "$url" >/dev/null
            done
            write PATCH "/v1/appScreenshots/$id" "$(jq -nc --arg i "$id" --arg m "$(md5 "$f")" \
                '{data:{type:"appScreenshots",id:$i,attributes:{uploaded:true,sourceFileChecksum:$m}}}')" >/dev/null
        fi
        echo "  uploaded $name: $id"
        ids="$ids $id"
    done
    [ "$DRY" = no ] || return 0
    write PATCH "/v1/appScreenshotSets/$sid/relationships/appScreenshots" \
        "$(printf '%s\n' $ids | jq -R . | jq -sc '{data: map({type:"appScreenshots",id:.})}')" >/dev/null
    # Apple checks each image after the upload; a wrong size fails here.
    for id in $ids; do
        n=0
        while :; do
            st=$(asc GET "/v1/appScreenshots/$id?fields[appScreenshots]=fileName,assetDeliveryState" \
                 | jq -r '"\(.data.attributes.fileName) \(.data.attributes.assetDeliveryState.state) \(.data.attributes.assetDeliveryState.errors // [] | map(.description) | join("; "))"')
            case "$st" in
                *" COMPLETE"*) echo "  $st"; break ;;
                *" FAILED"*) echo "  $st" >&2; exit 1 ;;
            esac
            n=$((n + 1)); [ "$n" -lt 40 ] || { echo "  still processing: $st" >&2; exit 1; }
            sleep 6
        done
    done
}

echo "iPhone:"
# shellcheck disable=SC2086
replace "$(set_for '^APP_IPHONE_6[79]$' APP_IPHONE_67)" $iphone
if [ -n "$imessage" ]; then
    echo "iMessage:"
    # shellcheck disable=SC2086
    replace "$(set_for '^IMESSAGE_APP_IPHONE_6[79]$' IMESSAGE_APP_IPHONE_67)" $imessage
fi
echo "done: $VERSION has the screenshots in $DIR"
