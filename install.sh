#!/usr/bin/env bash
# Incremental installer for https://github.com/zogwosh/zog_skills
# Copies skills/<name>/ into the current project's .agents/skills/<name>/.
# Safe to re-run. Requires bash and git only.
set -eu
set -o pipefail

DEFAULT_REPO="https://github.com/zogwosh/zog_skills.git"
MANIFEST_NAME=".zog-skills-manifest"
HEADER_1="# Managed by zog-skills (https://github.com/zogwosh/zog_skills)."
HEADER_2="# One skill name per line. Only these directories are updated or removed."

die() {
  printf 'zog-skills: %s\n' "$*" >&2
  exit 1
}

info() {
  printf 'zog-skills: %s\n' "$*"
}

usage() {
  cat <<'EOF'
Usage: install.sh [--target DIR] [--cache DIR] [--repo URL]

Run this inside the project that should receive the skills.
Each skills/<name>/ directory from the repo is copied to DIR/<name>
(default DIR: ./.agents/skills).

  --target DIR   Destination directory (overrides ZOG_SKILLS_TARGET)
  --cache DIR    Git cache directory (overrides ZOG_SKILLS_CACHE)
  --repo URL     Git remote to clone (overrides ZOG_SKILLS_REPO)

Environment:
  ZOG_SKILLS_TARGET   Destination directory
  ZOG_SKILLS_CACHE    Git cache (default: $XDG_CACHE_HOME/zog-skills
                      or ~/.cache/zog-skills)
  ZOG_SKILLS_REPO     Git remote (default: the zog_skills GitHub repo)

Owned skill directories are recorded in DIR/.zog-skills-manifest.
Only those directories are replaced or removed. Other files under
.agents are left alone.
EOF
}

expand_tilde() {
  case "$1" in
    "~") printf '%s' "${HOME:-}" ;;
    "~/"*) printf '%s/%s' "${HOME:-}" "${1#"~/"}" ;;
    *) printf '%s' "$1" ;;
  esac
}

path_dirname() {
  local d
  case "$1" in
    /) printf '/' ;;
    */*)
      d="${1%/*}"
      if [[ -z "$d" ]]; then
        printf '/'
      else
        printf '%s' "$d"
      fi
      ;;
    *) printf '%s' "." ;;
  esac
}

path_basename() {
  printf '%s' "${1##*/}"
}

abs_dir() {
  (cd "$1" && pwd -P)
}

normalize_repo() {
  local url="$1"
  url="${url%/}"
  url="${url%.git}"
  printf '%s' "$url"
}

is_safe_name() {
  local name="$1"
  case "$name" in
    "" | "." | "..") return 1 ;;
    *$'\n'* | *$'\r'* | *$'\t'*) return 1 ;;
    *[/\\]*) return 1 ;;
    *":"* | *"*"* | *"?"* | *"\""* | *"<"* | *">"* | *"|"*) return 1 ;;
  esac
  return 0
}

in_list() {
  local name="$1" file="$2"
  [[ -s "$file" ]] || return 1
  grep -Fxq -- "$name" "$file"
}

resolve_dir() {
  local d="$1" target guard=0
  while [[ -L "$d" ]]; do
    guard=$((guard + 1))
    if [[ "$guard" -gt 20 ]]; then
      die "too many symlinks: $1"
    fi
    target="$(readlink "$d")" || die "cannot read symlink: $d"
    case "$target" in
      /*) d="$target" ;;
      *) d="$(path_dirname "$d")/$target" ;;
    esac
  done
  [[ -d "$d" ]] || die "skill is not a directory: $1"
  abs_dir "$d"
}

write_manifest() {
  local listfile="$1" tmp="$target/$MANIFEST_NAME.tmp"
  if [[ -d "$target/$MANIFEST_NAME" && ! -L "$target/$MANIFEST_NAME" ]]; then
    die "manifest path is a directory: $target/$MANIFEST_NAME"
  fi
  {
    printf '%s\n' "$HEADER_1"
    printf '%s\n' "$HEADER_2"
    if [[ -s "$listfile" ]]; then
      LC_ALL=C sort -u -- "$listfile"
    fi
  } >"$tmp"
  mv "$tmp" "$target/$MANIFEST_NAME"
}

sync_owned_skill() {
  local src="$1" dest="$2" src_real
  src_real="$(resolve_dir "$src")"
  rm -rf "$work/staging" "$work/backup"
  mkdir -p "$work/staging" "$work/backup"
  cp -R "$src_real" "$work/staging/skill"
  mkdir -p -- "$(path_dirname "$dest")"
  if [[ -L "$dest" || -e "$dest" ]]; then
    mv "$dest" "$work/backup/old"
  fi
  if ! mv "$work/staging/skill" "$dest"; then
    if [[ -e "$work/backup/old" || -L "$work/backup/old" ]]; then
      mv "$work/backup/old" "$dest" || true
    fi
    die "failed to install $dest"
  fi
  # A symlink moved aside must be unlinked, not followed.
  if [[ -L "$work/backup/old" ]]; then
    rm "$work/backup/old"
  fi
  rm -rf "$work/backup"
}

TARGET_FLAG=""
CACHE_FLAG=""
REPO_FLAG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      [[ $# -ge 2 ]] || die "missing value for --target"
      TARGET_FLAG="$2"
      shift 2
      ;;
    --target=*)
      TARGET_FLAG="${1#--target=}"
      shift
      ;;
    --cache)
      [[ $# -ge 2 ]] || die "missing value for --cache"
      CACHE_FLAG="$2"
      shift 2
      ;;
    --cache=*)
      CACHE_FLAG="${1#--cache=}"
      shift
      ;;
    --repo)
      [[ $# -ge 2 ]] || die "missing value for --repo"
      REPO_FLAG="$2"
      shift 2
      ;;
    --repo=*)
      REPO_FLAG="${1#--repo=}"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

if [[ -n "$TARGET_FLAG" ]]; then
  target="$(expand_tilde "$TARGET_FLAG")"
elif [[ -n "${ZOG_SKILLS_TARGET:-}" ]]; then
  target="$(expand_tilde "$ZOG_SKILLS_TARGET")"
else
  target="$PWD/.agents/skills"
fi

if [[ -n "$CACHE_FLAG" ]]; then
  cache="$(expand_tilde "$CACHE_FLAG")"
elif [[ -n "${ZOG_SKILLS_CACHE:-}" ]]; then
  cache="$(expand_tilde "$ZOG_SKILLS_CACHE")"
elif [[ -n "${XDG_CACHE_HOME:-}" ]]; then
  cache="$(expand_tilde "$XDG_CACHE_HOME")/zog-skills"
else
  [[ -n "${HOME:-}" ]] || die "HOME is not set"
  cache="$HOME/.cache/zog-skills"
fi

if [[ -n "$REPO_FLAG" ]]; then
  repo="$REPO_FLAG"
elif [[ -n "${ZOG_SKILLS_REPO:-}" ]]; then
  repo="$ZOG_SKILLS_REPO"
else
  repo="$DEFAULT_REPO"
fi

[[ -n "$target" ]] || die "target directory is empty"
[[ -n "$cache" ]] || die "cache directory is empty"
[[ -n "$repo" ]] || die "repo URL is empty"

command -v git >/dev/null 2>&1 || die "git is not installed"
export GIT_TERMINAL_PROMPT=0

cache_parent="$(path_dirname "$cache")"
mkdir -p -- "$cache_parent"
cache_parent="$(abs_dir "$cache_parent")"
cache="$cache_parent/$(path_basename "$cache")"

if [[ -e "$cache" ]]; then
  if [[ ! -d "$cache" ]] || ! git -C "$cache" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    die "cache exists but is not a git repository: $cache"
  fi
  actual="$(git -C "$cache" remote get-url origin 2>/dev/null)" || die "cache has no origin remote: $cache"
  if [[ "$(normalize_repo "$actual")" != "$(normalize_repo "$repo")" ]]; then
    die "cache at $cache tracks $actual, not $repo"
  fi
  dirty="$(git -C "$cache" status --porcelain)" || die "git status failed in $cache"
  if [[ -n "$dirty" ]]; then
    die "cache has uncommitted changes: $cache"
  fi
  info "updating $cache"
  if ! git -C "$cache" pull --ff-only --no-rebase --quiet; then
    die "git pull --ff-only failed in $cache"
  fi
else
  info "cloning into $cache"
  if ! git clone --quiet -- "$repo" "$cache"; then
    die "git clone failed: $repo"
  fi
fi

if [[ ! -d "$cache/skills" ]]; then
  die "repository has no skills directory"
fi

mkdir -p -- "$target"
target="$(abs_dir "$target")"
cache_skills="$(abs_dir "$cache/skills")"
if [[ "$target" == "$cache_skills" ]]; then
  die "target is the cache skills directory"
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/zog-skills.XXXXXX")"
trap 'rm -rf "$work"' EXIT
: >"$work/old"
: >"$work/repo"
: >"$work/synced"

if [[ -f "$target/$MANIFEST_NAME" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%"$'\r'"}"
    case "$line" in
      "" | \#*) continue ;;
    esac
    if ! is_safe_name "$line"; then
      die "unsafe skill name in manifest: $line"
    fi
    printf '%s\n' "$line" >>"$work/old"
  done <"$target/$MANIFEST_NAME"
elif [[ -e "$target/$MANIFEST_NAME" ]]; then
  die "manifest path is not a file: $target/$MANIFEST_NAME"
fi

shopt -s nullglob
for skill_path in "$cache/skills"/*; do
  [[ -d "$skill_path" ]] || continue
  name="$(path_basename "$skill_path")"
  case "$name" in
    .*) continue ;;
  esac
  if ! is_safe_name "$name"; then
    die "unsafe skill name: $name"
  fi
  printf '%s\n' "$name" >>"$work/repo"
done

while IFS= read -r name || [[ -n "$name" ]]; do
  [[ -z "$name" ]] && continue
  dest="$target/$name"
  if [[ -L "$dest" || -e "$dest" ]]; then
    if ! in_list "$name" "$work/old"; then
      printf 'zog-skills: skip %s (already exists and is not managed by this installer)\n' "$name" >&2
      continue
    fi
  fi
  sync_owned_skill "$cache/skills/$name" "$dest"
  printf '%s\n' "$name" >>"$work/synced"
  cat "$work/old" "$work/synced" >"$work/combined"
  write_manifest "$work/combined"
  info "synced $name"
done <"$work/repo"

while IFS= read -r name || [[ -n "$name" ]]; do
  [[ -z "$name" ]] && continue
  if in_list "$name" "$work/repo"; then
    continue
  fi
  dest="$target/$name"
  if [[ -L "$dest" ]]; then
    rm -- "$dest"
    info "removed $name"
  elif [[ -d "$dest" ]]; then
    rm -rf -- "$dest"
    info "removed $name"
  elif [[ -e "$dest" ]]; then
    printf 'zog-skills: not removing %s (not a directory)\n' "$name" >&2
  fi
done <"$work/old"

write_manifest "$work/synced"
count=0
if [[ -s "$work/synced" ]]; then
  count="$(LC_ALL=C sort -u -- "$work/synced" | wc -l | tr -d '[:space:]')"
fi
info "synced $count skill(s) into $target"
