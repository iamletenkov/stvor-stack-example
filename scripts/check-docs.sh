#!/bin/sh
# Относительные ссылки в README и главах должны работать и после клонирования.
set -eu
test -s docs/README.md || { echo "Нет docs/README.md" >&2; exit 1; }
for file in README.md docs/*.md; do
  dir=$(dirname "$file")
  awk '/^```/ { code=!code; next } !code {
    while (match($0, /\]\([^)]+\)/)) {
      print substr($0, RSTART+2, RLENGTH-3)
      $0=substr($0, RSTART+RLENGTH)
    }
  }' "$file" | while IFS= read -r link; do
    case "$link" in https://*|http://*|"#"*) continue ;; esac
    test -e "$dir/${link%%#*}" || { echo "$file → $link: нет файла" >&2; exit 1; }
  done
done
for chapter in docs/[0-9][0-9]-*.md; do
  grep -Fq "](${chapter#docs/})" docs/README.md || { echo "$chapter: нет в содержании" >&2; exit 1; }
  grep -Fq '](README.md)' "$chapter" || { echo "$chapter: нет ссылки на содержание" >&2; exit 1; }
done
