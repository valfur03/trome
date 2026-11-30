#!/bin/sh
set -eu

usage() {
    echo "Usage: $0 render <output folder> <xcodebuild test command...>" >&2
    echo "       Run it through the Simulator lock, in ios/: ./scripts/sim-lock.sh job ./scripts/simulator.sh reset ./scripts/simulator.sh with-destination $0 render ..." >&2
    echo "       $0 report <output folder>   (on the Mac, after the render: the too tall renders, the cut texts and the breaches of the cut rules)" >&2
    echo "       It draws in the languages of RENDER_LANGUAGES (default: fr; for example \"fr en\"), each in its own folder: <output folder>/fr, <output folder>/en" >&2
    exit 1
}

[ $# -ge 2 ] || usage
mode=$1
out=$2
shift 2
scripts=$(cd "$(dirname "$0")" && pwd)
languages=${RENDER_LANGUAGES:-fr}

region() {
    case "$1" in
        fr) echo FR ;;
        *) echo US ;;
    esac
}

report() {
    dir=$1
    csv="$dir/heights.csv"
    [ -f "$csv" ] || { echo "No $csv: run make live-activity-render first" >&2; exit 1; }
    renders=$(($(wc -l < "$csv") - 1))
    over="$dir/too-tall.csv"
    head -1 "$csv" > "$over"
    grep ',true$' "$csv" >> "$over" || true
    images=$(find "$dir" -name '*.png' | wc -l | tr -d ' ')
    echo "== Language: $2"
    echo "Renders: $renders (every station and page). Images: $images, in $dir"
    echo "Too tall for their text size, in $2: $(($(wc -l < "$over") - 1)) (list: $over)"
    sed 1d "$over" | awk -F, '{ print "  " $(NF-4) " " $(NF-3) " (limit " $(NF-1) " pt)" }' | sort | uniq -c
    names="$dir/cut-station-names.csv"
    if [ -f "$names" ]; then
        echo "Station names cut in the header, in $2: $(sed 1d "$names" | cut -d'"' -f2 | sort -u | wc -l | tr -d ' ') stations (list: $names)"
        sed 1d "$names" | awk -F, '{ print "  " $(NF-3) " " $(NF-2) }' | sort | uniq -c
        echo "Of them, cut before the characters that tell the station apart from the others: $(sed 1d "$names" | awk -F, '$NF + 0 > $(NF-1) + 0' | wc -l | tr -d ' ')"
        sed 1d "$names" | awk -F, '$NF + 0 > $(NF-1) + 0 { print "  " $0 }'
    fi
    cuts="$dir/cut-texts.txt"
    ocr="$dir/ocr.txt"
    # A failed text recognition skips the cut texts and the breaches of this language, which would be empty
    # and read as "nothing cut"; the next language still gives its too tall renders, and the report fails at its end.
    if ! find "$dir" -name '*.png' -print0 | xargs -0 swift "$scripts/live-activity-render-ocr.swift" > "$ocr"; then
        reading_failed=1
        return 0
    fi
    { grep -E '(…|\.\.\.)$' "$ocr" || true; } | sort > "$cuts"
    echo "Cut texts in the images (OCR, for a person to read): $(wc -l < "$cuts" | tr -d ' ') (list: $cuts)"
    head -40 "$cuts"
    swift "$scripts/live-activity-render-breaches.swift" "$dir"
}

case "$mode" in
    render)
        [ $# -gt 0 ] || usage
        rm -rf "$out"
        mkdir -p "$out"
        out=$(cd "$out" && pwd)
        start=$(date +%s)
        for language in $languages; do
            mkdir -p "$out/$language"
            TEST_RUNNER_RENDER_OUT="$out/$language" TEST_RUNNER_RENDER_LANGUAGE="$language" \
                "$@" -testLanguage "$language" -testRegion "$(region "$language")"
        done
        end=$(date +%s)
        echo "Simulator time of the render: $((end - start)) s" | tee "$out/simulator-seconds.txt"
        ;;
    report)
        reading_failed=0
        for language in $languages; do
            report "$out/$language" "$language"
        done
        cat "$out/simulator-seconds.txt" 2> /dev/null || true
        if [ "$reading_failed" -eq 1 ]; then
            echo "The text recognition of this Mac failed, so the cut texts and the breaches cannot be listed" >&2
            exit 1
        fi
        ;;
    *)
        usage
        ;;
esac
