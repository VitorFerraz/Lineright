#!/bin/bash
# Builds the checker package that Lineright downloads during setup:
# LanguageTool with only English and Portuguese, plus a small Java runtime made with jlink.
#
#   scripts/build-engine.sh [work-dir]     -> work-dir/lineright-engine-<version>-arm64.tar.xz
#
# Both inputs are pinned by SHA-256. LanguageTool 6.8 has no official zip, so this uses the package that
# Homebrew builds from LanguageTool's v6.8 tag. Nothing is modified: the data of other
# languages is left out, so only English and Portuguese can be checked.
set -euo pipefail

ENGINE_VERSION="6.8-1"
LT_SHA=b4dd787dcc302d74d8401ba84ba6215be50efa0036eeb0661a607973f7755fd9
LT_URL="https://ghcr.io/v2/homebrew/core/languagetool/blobs/sha256:$LT_SHA"
JDK_SHA=2a88ccb044a8fb00957be93245da6357c11b55717511509d147cbcc5d93b2109
JDK_URL="https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.21.1_2.tar.gz"
MODULES=java.base,java.desktop,java.instrument,java.logging,java.management,java.naming,java.net.http,java.prefs,java.scripting,java.security.sasl,java.sql,java.transaction.xa,java.xml,jdk.crypto.ec,jdk.httpserver,jdk.localedata,jdk.unsupported

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${1:-$REPO/App/build/engine}"
mkdir -p "$WORK"; cd "$WORK"

fetch() { # url sha file [header]
    if ! echo "$2  $3" | shasum -a 256 -c --status 2>/dev/null; then
        curl -fsSL ${4:+-H "$4"} -o "$3" "$1"
        echo "$2  $3" | shasum -a 256 -c --status || { echo "Wrong SHA-256: $3" >&2; exit 1; }
    fi
}
fetch "$LT_URL" "$LT_SHA" languagetool.tar.gz "Authorization: Bearer QQ=="
fetch "$JDK_URL" "$JDK_SHA" jdk.tar.gz

SRC="$(mktemp -d "$WORK/src.XXXXXX")"
trap 'rm -rf "$SRC"' EXIT
tar -xzf languagetool.tar.gz -C "$SRC"
tar -xzf jdk.tar.gz -C "$SRC"
LT="$(echo "$SRC"/languagetool/*/libexec)"
JDK="$(echo "$SRC"/jdk-*/Contents/Home)"
OUT="$SRC/engine"
mkdir "$OUT"

# German number formats: LanguageTool's Portuguese unit rules use them for the decimal comma.
"$JDK/bin/jlink" --add-modules "$MODULES" --strip-java-debug-attributes --no-header-files --no-man-pages --include-locales=en,pt,de \
    --output "$OUT/java"
mv "$LT" "$OUT/languagetool"
cd "$OUT/languagetool"

# Other languages' data. Code stays, because every language is registered at start, and so does
# common_words.txt, which the language detector reads for all of them.
for dir in org/languagetool/resource/*/ org/languagetool/rules/*/; do
    case "$(basename "$dir")" in en|pt) ;; *) find "$dir" -type f ! -name common_words.txt ! -name '*.class' -delete ;; esac
done
find org -type d -empty -delete
( cd libs && rm -f asturian-pos-dict.jar catalan-pos-dict.jar dutch-pos-dict.jar french-pos-dict.jar \
    german-pos-dict.jar spanish-pos-dict.jar languagetool-ga-dicts.jar morfologik-ukrainian-lt.jar \
    morfologik-crh-lt.jar morphology-el.jar hanlp.jar lucene-gosen-ipadic.jar jwordsplitter.jar \
    languagetool-core-tests.jar junit.jar hamcrest-core.jar )
rm -f languagetool.jar languagetool-commandline.jar testrules.* CHANGES.txt
cp "$REPO/THIRD-PARTY-NOTICES.md" "$OUT/NOTICES.md"
echo "$ENGINE_VERSION" > "$OUT/VERSION"

# Fixed dates, owner and order, so two packages can be compared file by file.
cd "$SRC"
find engine -exec touch -h -t 202601010000 {} +
FILE="$WORK/lineright-engine-$ENGINE_VERSION-arm64.tar.xz"
find engine \( -type f -o -type l \) | LC_ALL=C sort > files.txt
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname '' --gname '' --options 'xz:compression-level=6,xz:threads=0' \
    -cJf "$FILE" -T files.txt
echo "bytes:    $(stat -f %z "$FILE")"
echo "unpacked: $(du -sk engine | cut -f1) KB"
echo "sha256:   $(shasum -a 256 "$FILE" | cut -d' ' -f1)"
echo "file:     $FILE"
