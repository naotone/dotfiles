#!/bin/bash
set -euo pipefail

# @raycast.schemaVersion 1
# @raycast.title Copy YouTube Transcript
# @raycast.packageName Safari
# @raycast.mode compact
# @raycast.icon 📋
# @raycast.description Copy the full transcript of the current YouTube video in Safari

script_dir="$(cd "$(dirname "$0")" && pwd)"
source="$(< "$script_dir/lib/youtube-transcript.js")"
token="$(uuidgen)"
mode="${1:-}"

if ! result="$(osascript - "$source" "$token" 2>/dev/null <<'APPLESCRIPT'
on run argv
    set safariBundleID to "com.apple.Safari"
    set requestToken to item 2 of argv
    set startScript to (item 1 of argv) & "('" & requestToken & "')"
    set pollScript to "window.__raycastYouTubeTranscript?.take('" & requestToken & "') ?? 'page-changed'"
    set missingDocumentStatus to "no-tab"

    try
        using terms from application "/Applications/Safari.app"
            with timeout of 5 seconds
                tell application id safariBundleID
                    set activeDocument to front document
                    if not my isYouTubeWatch(URL of activeDocument) then return "unsupported"
                    set missingDocumentStatus to "page-changed"
                    set response to do JavaScript startScript in activeDocument

                    repeat 260 times
                        if response is not "pending" then return response
                        delay 0.25
                        set activeDocument to front document
                        if not my isYouTubeWatch(URL of activeDocument) then return "page-changed"
                        set response to do JavaScript pollScript in activeDocument
                    end repeat

                    if response is "pending" then return "timeout"
                    return response
                end tell
            end timeout
        end using terms from
    on error errorMessage number errorNumber
        if errorNumber is -1743 then return "automation-denied"
        if errorNumber is -1712 then return "timeout"
        if errorNumber is -1728 or errorNumber is -1719 or errorNumber is -600 then return missingDocumentStatus
        if errorMessage contains "JavaScript" or errorNumber is -2700 then return "javascript-denied"
        return "unexpected"
    end try
end run

on isYouTubeWatch(tabURL)
    if tabURL is missing value then return false
    return tabURL starts with "https://www.youtube.com/watch?" or tabURL starts with "https://youtube.com/watch?"
end isYouTubeWatch
APPLESCRIPT
)"; then
    result=unexpected
fi

case "$result" in
    ok$'\n'?*)
        transcript="${result#*$'\n'}"
        if [[ "$mode" == --stdout ]]; then
            printf '%s' "$transcript"
            exit 0
        fi
        if ! printf '%s' "$transcript" | LC_ALL=en_US.UTF-8 pbcopy; then
            echo 'クリップボードに書き込めなかった'
            exit 1
        fi
        echo '文字起こしをコピーした'
        exit 0
        ;;
    no-tab) message='Safariの選択中のタブを取得できなかった' ;;
    unsupported) message='Safariの選択中のタブがYouTubeの動画ページではない' ;;
    unavailable) message='この動画で文字起こしを利用できない' ;;
    page-changed) message='取得中にSafariのタブまたは動画が変わった' ;;
    timeout) message='文字起こしの読み込みがタイムアウトした' ;;
    incomplete) message='文字起こしを末尾まで確認できなかった' ;;
    filtered) message='文字起こしの検索を解除すると全文をコピーできる' ;;
    busy) message='このタブで文字起こしを取得中' ;;
    automation-denied) message='macOSのオートメーション設定でRaycastからSafariへのアクセスを許可する必要がある' ;;
    javascript-denied) message='Safariの開発者設定で「AppleイベントからのJavaScriptを許可」を確認する必要がある' ;;
    *) message='Safariから文字起こしを取得できなかった' ;;
esac
if [[ "$mode" == --stdout ]]; then
    printf '%s\n' "$message" >&2
else
    printf '%s\n' "$message"
fi
exit 1
