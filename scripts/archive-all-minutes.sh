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

minute_dir_for() {
  start_time="$1"
  uuid="$2"
  base="$OUT_DIR/$(created_time_name "$start_time")"

  if [ -f "$base/list-item.json" ]; then
    existing_uuid="$(jq -r '.uuid // empty' "$base/list-item.json" 2>/dev/null)"
    if [ "$existing_uuid" = "$uuid" ]; then
      printf '%s' "$base"
      return 0
    fi
  fi

  if [ ! -e "$base" ]; then
    printf '%s' "$base"
    return 0
  fi

  idx=2
  while :; do
    candidate="${base}_${idx}"
    if [ ! -e "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
    if [ -f "$candidate/list-item.json" ]; then
      existing_uuid="$(jq -r '.uuid // empty' "$candidate/list-item.json" 2>/dev/null)"
      if [ "$existing_uuid" = "$uuid" ]; then
        printf '%s' "$candidate"
        return 0
      fi
    fi
    idx=$((idx + 1))
  done
}

ext_from_url() {
  clean_url="$(printf '%s' "$1" | sed 's/[?#].*$//')"
  ext="${clean_url##*.}"
  case "$ext" in
    mp3|m4a|mp4|wav|aac|ogg|webm) printf '%s' "$ext" ;;
    *) printf 'mp3' ;;
  esac
}

json_ok() {
  printf '%s' "$1" | jq -e '(.success == true) or (.response.content.success == true)' >/dev/null 2>&1
}

write_command_json() {
  out="$1"
  shift
  "$@" </dev/null > "$out" 2>"$out.stderr"
  code=$?
  if [ "$code" -ne 0 ]; then
    jq -n \
      --arg code "$code" \
      --arg stderr "$(cat "$out.stderr")" \
      '{success:false, error:{code:($code|tonumber), message:$stderr}}' > "$out"
  fi
  rm -f "$out.stderr"
}

extract_summary_parts() {
  summary_json="$1"
  dir="$2"

  jq -r '.result.fullSummary // .response.content.result.fullSummary // empty' "$summary_json" > "$dir/ai-summary.md"

  awk '
    /^## / { if (title != "") print title "\t" start "\t" NR-1; title=$0; start=NR }
    END { if (title != "") print title "\t" start "\t" NR }
  ' "$dir/ai-summary.md" > "$dir/chapters.tsv"

  awk '
    /^> ###### AI洞察/ {capture=1; next}
    capture && /^> \*\*📌 你的笔记备忘/ {capture=0}
    capture {sub(/^> ?/, ""); print}
  ' "$dir/ai-summary.md" | sed '/^[[:space:]]*$/d' > "$dir/analysis.txt"

  awk '
    /^> \*\*📌 你的笔记备忘/ {capture=1; next}
    capture {sub(/^> ?/, ""); print}
  ' "$dir/ai-summary.md" | sed '/^[[:space:]]*$/d' > "$dir/notes.txt"
}

write_transcription_text() {
  transcription_json="$1"
  out="$2"
  jq -r '
    .result.paragraphList[]? |
    [
      ((.startTime // 0) / 1000 | floor | tostring),
      (.speakerDisplay.nickName // .nickName // "unknown"),
      (.paragraph // "")
    ] | @tsv
  ' "$transcription_json" > "$out"
}

download_audio() {
  uuid="$1"
  dir="$2"
  title_safe="$3"

  audio_json="$dir/audio-url.json"
  write_command_json "$audio_json" dws mcp minutes query_minutes_audio_url --taskUuid "$uuid" --format json
  url="$(jq -r '.response.content.result.audioUrl // empty' "$audio_json" 2>/dev/null)"
  if [ -z "$url" ]; then
    printf 'audio url unavailable\n' > "$dir/audio-download.error"
    return 1
  fi

  ext="$(ext_from_url "$url")"
  out_file="$dir/audio.$ext"
  tmp_file="$out_file.part"
  if [ -f "$out_file" ]; then
    return 0
  fi

  printf '  audio: %s\n' "$title_safe"
  if curl -fL --retry 3 --retry-delay 2 "$url" -o "$tmp_file" </dev/null; then
    mv "$tmp_file" "$out_file"
    return 0
  fi

  rm -f "$tmp_file"
  printf 'audio download failed\n' > "$dir/audio-download.error"
  return 1
}

archive_one() {
  item_json="$1"
  uuid="$(printf '%s' "$item_json" | jq -r '.uuid')"
  title="$(printf '%s' "$item_json" | jq -r '.title')"
  start_time="$(printf '%s' "$item_json" | jq -r '.startTime')"
  [ -z "$uuid" ] && return 0

  title_safe="$(safe_name "$title")"
  minute_dir="$(minute_dir_for "$start_time" "$uuid")"
  mkdir -p "$minute_dir"

  printf '%s\n' "$item_json" | jq '.' > "$minute_dir/list-item.json"
  printf '\nArchive: %s\n' "$title_safe"

  write_command_json "$minute_dir/info.json" dws minutes get info --id "$uuid" --format json
  write_command_json "$minute_dir/summary.json" dws minutes get summary --id "$uuid" --format json
  write_command_json "$minute_dir/keywords.json" dws minutes get keywords --id "$uuid" --format json
  write_command_json "$minute_dir/todos.json" dws minutes get todos --id "$uuid" --format json
  write_command_json "$minute_dir/mind-graph-status.json" dws mcp minutes query_mind_graph_status --taskUuid "$uuid" --format json

  extract_summary_parts "$minute_dir/summary.json" "$minute_dir"

  write_command_json "$minute_dir/transcription.json" dws minutes get transcription --id "$uuid" --format json
  write_transcription_text "$minute_dir/transcription.json" "$minute_dir/transcription.tsv"

  download_audio "$uuid" "$minute_dir" "$title_safe" || true

  jq -cn \
    --arg uuid "$uuid" \
    --arg title "$title" \
    --arg startTime "$start_time" \
    --arg dir "$minute_dir" \
    '{uuid:$uuid,title:$title,startTime:$startTime,dir:$dir}' >> "$OUT_DIR/manifest.jsonl"
}

need_cmd dws
need_cmd jq
need_cmd curl

mkdir -p "$OUT_DIR"
: > "$OUT_DIR/manifest.jsonl"
: > "$OUT_DIR/failures.tsv"

printf 'Archiving DingTalk minutes to: %s\n' "$OUT_DIR"

next_token=""
page=1

while :; do
  printf '\nPage %s...\n' "$page"
  if [ -n "$next_token" ]; then
    list_json="$(dws minutes list all --max "$PAGE_SIZE" --next-token "$next_token" --format json)"
  else
    list_json="$(dws minutes list all --max "$PAGE_SIZE" --format json)"
  fi

  if [ "$(printf '%s' "$list_json" | jq -r '.success // false')" != "true" ]; then
    printf 'failed to list minutes on page %s\n' "$page" >&2
    printf 'LIST_PAGE_%s\t%s\n' "$page" "$(printf '%s' "$list_json" | jq -c '.')" >> "$OUT_DIR/failures.tsv"
    break
  fi

  count="$(printf '%s' "$list_json" | jq '.result.itemList | length')"
  [ "$count" -eq 0 ] && break

  items_file="$OUT_DIR/.page-$page.jsonl"
  printf '%s' "$list_json" |
    jq -c '.result.itemList[] | {uuid, title: (.title // "untitled"), startTime: (.startTime // 0 | tostring)}' > "$items_file"

  while IFS= read -r item_json; do
    archive_one "$item_json"
  done < "$items_file"
  rm -f "$items_file"

  next_token="$(printf '%s' "$list_json" | jq -r '.result.nextToken // empty')"
  has_more="$(printf '%s' "$list_json" | jq -r '.result.hasMore // false')"
  [ "$has_more" != "true" ] && break
  [ -z "$next_token" ] && break
  page=$((page + 1))
done

find "$OUT_DIR" -name '*.part' -delete

printf '\nDone.\n'
printf 'Manifest: %s\n' "$OUT_DIR/manifest.jsonl"
printf 'Failures: %s\n' "$OUT_DIR/failures.tsv"
