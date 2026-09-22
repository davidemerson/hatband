#!/bin/sh
# Takes a build that release.yml has already uploaded and walks it through App
# Store Connect to a review submission: wait for processing, find or make the
# version, attach the build, set the release note, submit.
#
#   scripts/submit-release.sh --preflight VERSION      refuse if review is busy, then stop
#   scripts/submit-release.sh --dry-run VERSION BUILD  every read, no write
#   scripts/submit-release.sh --resubmit VERSION BUILD after a rejection; see below
#   scripts/submit-release.sh VERSION BUILD
#
# Exit 2 means it refused because App Review is busy with this app, or because
# the version is in a state it may not edit. That is the expected answer while a
# version is in flight, and it is what keeps a tag from disturbing a review
# already under way.
#
# UNRESOLVED_ISSUES is deliberately NOT busy: a submission sits in that state
# until a person acts, so treating it as busy would jam every release after a
# rejection. What it needs instead is one of two paths, and which one depends on
# whether its item is the version being shipped -- see step 5.
#
# Reads ASC_APP_ID, ASC_COPYRIGHT, ASC_WHATS_NEW, ASC_BUILD_TIMEOUT, ASC_POLL,
# and whatever scripts/asc.sh needs for the key.
set -eu
cd "$(dirname "$0")/.."

APP=${ASC_APP_ID:-6809843834}
POLL=${ASC_POLL:-30}
TIMEOUT=${ASC_BUILD_TIMEOUT:-2700}
DRY=no
PREFLIGHT=no
RESUBMIT=no

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=yes; shift ;;
        --preflight) PREFLIGHT=yes; shift ;;
        --resubmit) RESUBMIT=yes; shift ;;
        --) shift; break ;;
        -*) echo "usage: submit-release.sh [--preflight] [--dry-run] [--resubmit] VERSION [BUILD]" >&2; exit 1 ;;
        *) break ;;
    esac
done

VERSION=${1:?usage: submit-release.sh [--preflight] [--dry-run] [--resubmit] VERSION [BUILD]}
BUILD=${2:-}

asc() { scripts/asc.sh "$@"; }

# A dry run never writes, so anything it "creates" has no id. Ids it invents are
# marked, and reads against one answer empty rather than 404ing the whole script
# -- which is what the real API does, and what an earlier stub hid.
stub() { case "$1" in DRY-RUN-*) return 0 ;; *) return 1 ;; esac; }

stubs=0
mutate() {
    if [ "$DRY" = yes ]; then
        printf 'would %s %s\n' "$1" "$2" >&2
        if [ -n "${3:-}" ]; then printf '  %s\n' "$3" >&2; fi
        stubs=$((stubs + 1))
        printf '{"data":{"id":"DRY-RUN-%s"}}\n' "$stubs"
        return 0
    fi
    asc "$@"
}

# Reads go through here so a path naming a stub id answers empty instead of
# killing the run under set -e.
read_json() {
    case "$1" in
        */DRY-RUN-*|*DRY-RUN-*) printf '{"data":[]}\n'; return 0 ;;
    esac
    asc GET "$1"
}

# --- 0. Who is holding App Review right now ----------------------------------
# Gate on the submission's state, never the item's: a submission can read
# WAITING_FOR_REVIEW while its only item still reads READY_FOR_REVIEW.
busy='"WAITING_FOR_REVIEW","IN_REVIEW","CANCELING","COMPLETING"'
submissions() {
    asc GET "/v1/reviewSubmissions?filter[app]=$APP&limit=200&fields[reviewSubmissions]=state,platform,submittedDate"
}
subs=$(submissions)
inflight=$(printf '%s' "$subs" | jq -r --argjson busy "[$busy]" \
    '.data[] | select(.attributes.state as $s | $busy | index($s))
     | "\(.id)  \(.attributes.state)  submitted \(.attributes.submittedDate // "never")"')
if [ -n "$inflight" ]; then
    echo "refusing: App Review already holds a submission for app $APP" >&2
    printf '  %s\n' "$inflight" >&2
    exit 2
fi

# A rejected submission waiting on us. Not busy, but not nothing either.
stuck=$(printf '%s' "$subs" | jq -r '[.data[] | select(.attributes.state == "UNRESOLVED_ISSUES")][0].id // empty')
if [ "$PREFLIGHT" = yes ]; then
    if [ -n "$stuck" ]; then
        echo "preflight: submission $stuck has unresolved issues and is waiting on you, not on Apple"
    else
        echo "preflight: nothing in flight for app $APP"
    fi
    exit 0
fi

: "${BUILD:?a build number is required unless --preflight}"

# A never-sent draft from an aborted run is reusable rather than an obstacle.
draft=$(printf '%s' "$subs" | jq -r \
    '[.data[] | select(.attributes.state == "READY_FOR_REVIEW" and .attributes.submittedDate == null)][0].id // empty')

# --- 1. Wait for the build to finish processing ------------------------------
echo "waiting for build $VERSION ($BUILD) to process"
waited=0
buildid=
while :; do
    r=$(asc GET "/v1/builds?filter[app]=$APP&filter[version]=$BUILD&filter[preReleaseVersion.version]=$VERSION&fields[builds]=version,processingState")
    state=$(printf '%s' "$r" | jq -r '.data[0].attributes.processingState // empty')
    case "$state" in
        VALID) buildid=$(printf '%s' "$r" | jq -r '.data[0].id'); break ;;
        FAILED|INVALID) echo "build $BUILD is $state" >&2; exit 1 ;;
    esac
    if [ "$waited" -ge "$TIMEOUT" ]; then
        echo "build $BUILD is still ${state:-absent} after ${waited}s" >&2; exit 1
    fi
    if [ $((waited % (POLL * 5))) -eq 0 ]; then
        echo "  ${state:-not uploaded yet}, ${waited}s"
    fi
    sleep "$POLL"; waited=$((waited + POLL))
done
echo "build $BUILD is VALID: $buildid"

# --- 2. Find or create the App Store version ---------------------------------
versions=$(asc GET "/v1/apps/$APP/appStoreVersions?limit=200&fields[appStoreVersions]=versionString,appVersionState,releaseType,copyright")
total=$(printf '%s' "$versions" | jq -r '.data | length')
vid=$(printf '%s' "$versions" | jq -r --arg v "$VERSION" \
    '.data[] | select(.attributes.versionString == $v) | .id' | head -1)

if [ -n "$vid" ]; then
    existed=yes
    vstate=$(printf '%s' "$versions" | jq -r --arg i "$vid" '.data[] | select(.id == $i) | .attributes.appVersionState')
    case "$vstate" in
        PREPARE_FOR_SUBMISSION|DEVELOPER_REJECTED|REJECTED|METADATA_REJECTED|INVALID_BINARY|READY_FOR_REVIEW) ;;
        *) echo "refusing: version $VERSION is $vstate, which is not editable" >&2; exit 2 ;;
    esac
    echo "version $VERSION exists ($vstate): $vid"
else
    existed=no
    copyright=${ASC_COPYRIGHT:-$(printf '%s' "$versions" | jq -r '[.data[].attributes.copyright | select(. != null)][0] // empty')}
    body=$(jq -nc --arg v "$VERSION" --arg app "$APP" --arg c "$copyright" \
        '{data:{type:"appStoreVersions",
                attributes:({platform:"IOS",versionString:$v,releaseType:"MANUAL"}
                            + (if $c == "" then {} else {copyright:$c} end)),
                relationships:{app:{data:{type:"apps",id:$app}}}}}')
    vid=$(mutate POST /v1/appStoreVersions "$body" | jq -r '.data.id')
    echo "created version $VERSION: $vid"
fi

# --- 3. Decide the release note before anything is written -------------------
# whatsNew rejects the whole PATCH on an app's first version, so it is skipped
# there and isolated in its own request everywhere else. $total counted the
# app's versions before this run may have added one, so the target is the app's
# first if it was the only one there was, or if there were none.
if [ "$total" -eq 0 ] || { [ "$total" -eq 1 ] && [ "$existed" = yes ]; }; then
    first=yes
else
    first=no
fi

# Only an annotated tag has a body of its own. `actions/checkout` can leave
# refs/tags/X pointing straight at the commit, and then %(contents:body) falls
# back to the *commit* message without saying so -- which put a commit message
# in front of customers as the release note for 1.0.1 before it was caught by
# eye. Read the body only from a real tag object, and say so when there is not
# one rather than shipping whatever git hands back.
tag_body() {
    [ "$(git cat-file -t "v$VERSION" 2>/dev/null || echo none)" = tag ] || {
        echo "warning: v$VERSION is not an annotated tag object here, so it has no" >&2
        echo "  body of its own. Fetch it with:" >&2
        echo "    git fetch --force origin refs/tags/v$VERSION:refs/tags/v$VERSION" >&2
        return 0
    }
    git tag -l --format='%(contents:body)' "v$VERSION" 2>/dev/null || true
}
notes=${ASC_WHATS_NEW:-$(tag_body)}
notes=$(printf '%s\n' "$notes" | awk 'NF{last=NR} {line[NR]=$0} END{for(i=1;i<=last;i++) print line[i]}')

# release.yml refuses a body-less tag in its first seconds, so reaching here
# without a note means the script was run by hand. Say so and carry on rather
# than throwing away a build number: Apple refuses whatsNew on a genuinely first
# version anyway, and this heuristic cannot tell that from a withdrawn one.
if [ "$first" = yes ]; then
    echo "first version of this app: skipping whatsNew, which would reject the PATCH"
elif [ -z "$notes" ]; then
    echo "warning: tag v$VERSION has no message body, so this version gets no release note." >&2
    echo "  cut the tag as: git tag -s v$VERSION -F notes.txt, where notes.txt is" >&2
    echo "  a subject line, a blank line, then the note customers read." >&2
fi

# --- 4. Attach the build, hold the release, set the note ---------------------
# Three requests rather than one, so a failure names which of them failed.
mutate PATCH "/v1/appStoreVersions/$vid/relationships/build" \
    "$(jq -nc --arg b "$buildid" '{data:{type:"builds",id:$b}}')" >/dev/null
echo "attached build $BUILD"

# MANUAL, not AFTER_APPROVAL: with a public app, an approval at three in the
# morning should not ship itself.
mutate PATCH "/v1/appStoreVersions/$vid" \
    "$(jq -nc --arg i "$vid" '{data:{type:"appStoreVersions",id:$i,attributes:{releaseType:"MANUAL"}}}')" >/dev/null
echo "release is manual"

if [ "$first" = no ] && [ -n "$notes" ]; then
    locs=$(read_json "/v1/appStoreVersions/$vid/appStoreVersionLocalizations?fields[appStoreVersionLocalizations]=locale,whatsNew")
    lid=$(printf '%s' "$locs" | jq -r '.data[] | select(.attributes.locale == "en-US") | .id' | head -1)
    if [ -n "$lid" ]; then
        b=$(jq -nc --arg i "$lid" --arg t "$notes" \
            '{data:{type:"appStoreVersionLocalizations",id:$i,attributes:{whatsNew:$t}}}')
        mutate PATCH "/v1/appStoreVersionLocalizations/$lid" "$b" >/dev/null \
            || echo "warning: whatsNew was refused; the version is otherwise ready" >&2
    else
        b=$(jq -nc --arg v "$vid" --arg t "$notes" \
            '{data:{type:"appStoreVersionLocalizations",
                    attributes:{locale:"en-US",whatsNew:$t},
                    relationships:{appStoreVersion:{data:{type:"appStoreVersions",id:$v}}}}}')
        mutate POST /v1/appStoreVersionLocalizations "$b" >/dev/null \
            || echo "warning: whatsNew was refused; the version is otherwise ready" >&2
    fi
    echo "release note set from the tag"
fi

# --- 5. Submit ---------------------------------------------------------------
# appStoreVersionSubmissions is deprecated in favour of reviewSubmissions.
#
# A submission in UNRESOLVED_ISSUES cannot take new items, and Apple allows its
# items to be edited once before resubmission. So if it already points at the
# version being shipped, the only move is to resubmit it in place; if it points
# at some other version, it has to be cancelled before a fresh one can open.
sid=
if [ -n "$stuck" ]; then
    stuck_vids=$(asc GET "/v1/reviewSubmissions/$stuck/items?fields[reviewSubmissionItems]=appStoreVersion" \
        | jq -r '.data[] | .relationships.appStoreVersion.data.id // empty')
    if printf '%s\n' "$stuck_vids" | grep -qx "$vid"; then
        if [ "$RESUBMIT" = no ]; then
            echo "refusing: submission $stuck has unresolved issues and already holds version $VERSION." >&2
            echo "  Resolve what App Review asked for, then re-run with --resubmit to send it back." >&2
            echo "  (Apple documents no behaviour for submitted:true on an UNRESOLVED_ISSUES" >&2
            echo "   submission, so this path is deliberately opt-in until it has been proven once.)" >&2
            exit 2
        fi
        sid=$stuck
        echo "resubmitting existing submission $sid, which already holds $VERSION"
    else
        echo "cancelling submission $stuck, which holds a different version"
        mutate PATCH "/v1/reviewSubmissions/$stuck" \
            "$(jq -nc --arg i "$stuck" '{data:{type:"reviewSubmissions",id:$i,attributes:{canceled:true}}}')" >/dev/null
        if [ "$DRY" = no ]; then
            settle=0
            while [ "$settle" -lt 300 ]; do
                s=$(asc GET "/v1/reviewSubmissions/$stuck?fields[reviewSubmissions]=state" | jq -r '.data.attributes.state')
                case "$s" in CANCELING|COMPLETING) ;; *) break ;; esac
                sleep 10; settle=$((settle + 10))
            done
        fi
    fi
fi

if [ -z "$sid" ] && [ -n "$draft" ]; then
    sid=$draft
    echo "reusing draft submission $sid"
fi

if [ -z "$sid" ]; then
    # Re-read: the build poll above can have run for 45 minutes, and a
    # submission opened in that window would take the documented 409.
    if [ "$DRY" = no ]; then
        late=$(submissions | jq -r --argjson busy "[$busy]" \
            '.data[] | select(.attributes.state as $s | $busy | index($s)) | .id')
        if [ -n "$late" ]; then
            echo "refusing: a submission opened while this build was processing: $late" >&2
            exit 2
        fi
    fi
    sid=$(mutate POST /v1/reviewSubmissions \
        "$(jq -nc --arg app "$APP" '{data:{type:"reviewSubmissions",attributes:{platform:"IOS"},relationships:{app:{data:{type:"apps",id:$app}}}}}')" \
        | jq -r '.data.id')
    echo "opened submission $sid"
    fresh=yes
else
    fresh=no
fi

# From here a failure would strand a half-built submission, which would block
# the next run. Cancel it on the way out unless we get to submitted -- but only
# one this run opened; an existing submission is not ours to cancel.
submitted=no
cancel_draft() {
    if [ "$submitted" = no ] && [ "$fresh" = yes ] && [ "$DRY" = no ] && [ -n "${sid:-}" ] && ! stub "$sid"; then
        echo "cancelling submission $sid" >&2
        scripts/asc.sh -i PATCH "/v1/reviewSubmissions/$sid" \
            "$(jq -nc --arg i "$sid" '{data:{type:"reviewSubmissions",id:$i,attributes:{canceled:true}}}')" >/dev/null 2>&1 || true
    fi
}
trap cancel_draft EXIT INT TERM HUP

if [ "$fresh" = yes ] || [ "$sid" = "$draft" ]; then
    mutate POST /v1/reviewSubmissionItems \
        "$(jq -nc --arg s "$sid" --arg v "$vid" \
           '{data:{type:"reviewSubmissionItems",relationships:{reviewSubmission:{data:{type:"reviewSubmissions",id:$s}},appStoreVersion:{data:{type:"appStoreVersions",id:$v}}}}}')" >/dev/null
    echo "added version $VERSION to the submission"
fi

mutate PATCH "/v1/reviewSubmissions/$sid" \
    "$(jq -nc --arg i "$sid" '{data:{type:"reviewSubmissions",id:$i,attributes:{submitted:true}}}')" >/dev/null
submitted=yes

if [ "$DRY" = yes ]; then
    echo "dry run: nothing was sent"
    exit 0
fi

state=$(asc GET "/v1/reviewSubmissions/$sid?fields[reviewSubmissions]=state,submittedDate" \
        | jq -r '"\(.data.attributes.state) \(.data.attributes.submittedDate // "")"')
echo "submitted $VERSION ($BUILD) for review: $state"
