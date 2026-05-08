#!/bin/sh
set -u

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/download}"
PAGE_SIZE="${DWS_MINUTES_PAGE_SIZE:-50}"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing required command: %s\n' "$1" >&2
    exit 1
  fi
}

safe_name() {
  printf '%s' "$1" |
    tr '/:[:cntrl:]' ' ' |
    sed 's/[\\?*"<>|]/_/g; s/[[:space:]][[:space:]]*/ /g; s/^ //; s/ $//' |
    cut -c 1-120
}

created_time_name() {
  ms="$1"
  seconds=$((ms / 1000))
  centis=$(((ms % 1000) / 10))

  if base="$(date -r "$seconds" '+%Y%m%d_%H%M%S' 2>/dev/null)"; then
    printf '%s%02d' "$base" "$centis"
    return 0
  fi
  if base="$(date -d "@$seconds" '+%Y%m%d_%H%M%S' 2>/dev/null)"; then
    printf '%s%02d' "$base" "$centis"
    return 0
  fi

  printf '%s' "$ms"
}

ext_from_url() {
  clean_url="$(printf '%s' "$1" | sed 's/[?#].*$//')"
  ext="${clean_url##*.}"
  case "$ext" in
    mp3|m4a|mp4|wav|aac|ogg|webm) printf '%s' "$ext" ;;
    *) printf 'mp3' ;;
  esac
}

need_cmd dws
need_cmd jq
need_cmd curl

mkdir -p "$OUT_DIR"
manifest="$OUT_DIR/manifest.jsonl"
failures="$OUT_DIR/failures.tsv"

: > "$manifest"
: > "$failures"

printf 'Downloading DingTalk minutes audio/video to: %s\n' "$OUT_DIR"

next_token=""
page=1
total_seen=0
total_downloaded=0
total_skipped=0
total_failed=0

while :; do
  printf '\nPage %s...\n' "$page"
  if [ -n "$next_token" ]; then
    list_json="$(dws minutes list all --max "$PAGE_SIZE" --next-token "$next_token" --format json)"
  else
    list_json="$(dws minutes list all --max "$PAGE_SIZE" --format json)"
  fi

  if [ "$(printf '%s' "$list_json" | jq -r '.success // false')" != "true" ]; then
    printf 'failed to list minutes on page %s\n' "$page" >&2
    printf 'LIST_PAGE_%s\t%s\n' "$page" "$(printf '%s' "$list_json" | jq -c '.')" >> "$failures"
    total_failed=$((total_failed + 1))
    break
  fi

  count="$(printf '%s' "$list_json" | jq '.result.itemList | length')"
  [ "$count" -eq 0 ] && break

  printf '%s' "$list_json" |
    jq -c '.result.itemList[] | {uuid, title: (.title // "untitled"), startTime: (.startTime // 0 | tostring)}' |
    while IFS= read -r item_json; do
      uuid="$(printf '%s' "$item_json" | jq -r '.uuid')"
      title="$(printf '%s' "$item_json" | jq -r '.title')"
      start_time="$(printf '%s' "$item_json" | jq -r '.startTime')"
      [ -z "$uuid" ] && continue
      total_seen=$((total_seen + 1))

      title_safe="$(safe_name "$title")"
      file_prefix="$(created_time_name "$start_time")"

      if ls "$OUT_DIR/${file_prefix}".* >/dev/null 2>&1; then
        printf '  skip existing: %s\n' "$title_safe"
        total_skipped=$((total_skipped + 1))
        continue
      fi

      audio_json="$(dws mcp minutes query_minutes_audio_url --taskUuid "$uuid" --format json </dev/null 2>&1)"
      url="$(printf '%s' "$audio_json" | jq -r '.response.content.result.audioUrl // empty' 2>/dev/null)"
      if [ -z "$url" ]; then
        printf '  no url: %s\n' "$title_safe"
        printf '%s\t%s\t%s\n' "$uuid" "$title" "$(printf '%s' "$audio_json" | tr '\n' ' ')" >> "$failures"
        total_failed=$((total_failed + 1))
        continue
      fi

      ext="$(ext_from_url "$url")"
      out_file="$OUT_DIR/${file_prefix}.${ext}"
      tmp_file="$out_file.part"

      printf '  download: %s\n' "$title_safe"
      if curl -fL --retry 3 --retry-delay 2 "$url" -o "$tmp_file" </dev/null; then
        mv "$tmp_file" "$out_file"
        printf '{"uuid":%s,"title":%s,"startTime":%s,"file":%s}\n' \
          "$(printf '%s' "$uuid" | jq -R .)" \
          "$(printf '%s' "$title" | jq -R .)" \
          "$(printf '%s' "$start_time" | jq -R .)" \
          "$(printf '%s' "$out_file" | jq -R .)" >> "$manifest"
        total_downloaded=$((total_downloaded + 1))
      else
        rm -f "$tmp_file"
        printf '  failed: %s\n' "$title_safe"
        printf '%s\t%s\tcurl failed\n' "$uuid" "$title" >> "$failures"
        total_failed=$((total_failed + 1))
      fi
    done

  next_token="$(printf '%s' "$list_json" | jq -r '.result.nextToken // empty')"
  has_more="$(printf '%s' "$list_json" | jq -r '.result.hasMore // false')"
  [ "$has_more" != "true" ] && break
  [ -z "$next_token" ] && break
  page=$((page + 1))
done

printf '\nDone.\n'
printf 'Manifest: %s\n' "$manifest"
printf 'Failures: %s\n' "$failures"
