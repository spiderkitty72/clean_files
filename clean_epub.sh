#!/usr/bin/env bash
#
# epub-clean.sh - strip watermarks and risky parts out of .epub files.
#
# What it does to each EPUB:
#   1. Deletes files whose names mention a watermark domain (e.g. the tiny
#      "oceanofpdf.com" file some copies carry in the zip root).
#   2. Removes the watermark footer links/paragraphs from every HTML page.
#   3. Deletes executable or script files that mail providers block
#      (.js .exe .bat .cmd .com .scr .vbs .jar .msi .dll .lnk ...),
#      removes <script> tags from pages, and drops their manifest entries.
#   4. Re-zips the book properly (mimetype first, uncompressed) and checks it.
#
# The original file is never touched. The cleaned copy is written next to it
# as "<name>.clean.epub" (or into --outdir).
#
# Needs: bash, unzip, zip, perl   (sudo apt install zip unzip perl)
#
# Usage:
#   epub-clean.sh book.epub [more.epub ...]
#   epub-clean.sh -o ~/cleaned *.epub
#   epub-clean.sh -d examplesite.com book.epub      # extra watermark domain
#   epub-clean.sh -n book.epub                      # dry run: report only
#   epub-clean.sh -r ~/Books                        # every .epub under a folder
#   epub-clean.sh -p book.epub                      # pause at the end (for terminal windows)
#
# Drag-and-drop on the desktop (Linux Mint / Cinnamon and most other desktops):
#   ./epub-clean.sh --install
# This puts a "Clean EPUB" launcher on your Desktop and a right-click
# "Clean EPUB" entry in Nemo. Drag .epub files onto the launcher and the
# script runs in a terminal window. Keep the .sh where it is after installing.
# (A plain .sh file can't take dropped files on Linux; the launcher can.)
#
set -u
set -o pipefail

SELF=$(readlink -f "$0")

# Watermark domains to remove. Add more here or with -d on the command line.
DOMAINS=("oceanofpdf.com")

# File extensions that get deleted from inside the book.
BAD_EXT_REGEX='\.(js|jse|exe|bat|cmd|com|scr|vbs|vbe|wsf|wsh|ps1|msi|dll|jar|lnk|hta|cpl|msc|pif|sh|apk)$'

OUTDIR=""
DRY=0
RECURSE=0
PAUSE=0

usage() {
  awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"
  exit "${1:-0}"
}

install_launchers() {
  local desk apps nemo
  desk=$(xdg-user-dir DESKTOP 2>/dev/null || true)
  [ -n "$desk" ] && [ -d "$desk" ] || desk="$HOME/Desktop"
  mkdir -p "$desk"

  # Desktop launcher: dropped files arrive as %F.
  local launcher="$desk/Clean EPUB.desktop"
  cat >"$launcher" <<EOF2
[Desktop Entry]
Type=Application
Name=Clean EPUB
Comment=Drop .epub files here to remove watermarks and risky parts
Exec="$SELF" -p %F
Icon=accessories-text-editor
Terminal=true
Categories=Utility;
MimeType=application/epub+zip;
EOF2
  chmod +x "$launcher"
  gio set "$launcher" metadata::trusted true 2>/dev/null || true
  echo "Created desktop launcher: $launcher"

  # Nemo right-click action (Linux Mint's file manager).
  nemo="$HOME/.local/share/nemo/actions"
  mkdir -p "$nemo"
  cat >"$nemo/clean-epub.nemo_action" <<EOF2
[Nemo Action]
Name=Clean EPUB
Comment=Remove watermarks and risky parts from the selected .epub files
Exec="$SELF" -p %F
Selection=NotNone
Extensions=epub;
Terminal=true
Icon-Name=accessories-text-editor
EOF2
  echo "Created Nemo right-click action: $nemo/clean-epub.nemo_action"
  echo
  echo "Done. Drag .epub files onto 'Clean EPUB' on your Desktop, or right-click"
  echo "an .epub in Nemo and choose 'Clean EPUB'. Don't move or rename this script"
  echo "afterwards, or re-run --install from its new location."
}

[ "${1:-}" = "--install" ] && { install_launchers; exit 0; }

while getopts ":o:d:nrph" opt; do
  case "$opt" in
    o) OUTDIR="$OPTARG" ;;
    d) DOMAINS+=("$OPTARG") ;;
    n) DRY=1 ;;
    r) RECURSE=1 ;;
    p) PAUSE=1 ;;
    h) usage 0 ;;
    *) echo "Unknown option: -$OPTARG" >&2; usage 1 ;;
  esac
done
shift $((OPTIND - 1))

if [ "$PAUSE" -eq 1 ]; then
  trap 'echo; read -r -n1 -s -p "Press any key to close..." </dev/tty 2>/dev/null || sleep 15; echo' EXIT
fi

if [ "$#" -lt 1 ]; then
  echo "Drag one or more .epub files onto the launcher, or run: $0 book.epub"
  exit 1
fi

for tool in unzip zip perl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

# Build one case-insensitive regex alternation from the domain list,
# with dots escaped:  oceanofpdf\.com|other\.site
DOMAIN_RE=""
for d in "${DOMAINS[@]}"; do
  esc=$(printf '%s' "$d" | sed 's/[][\.*^$+?(){}|/]/\\&/g')
  DOMAIN_RE="${DOMAIN_RE:+$DOMAIN_RE|}$esc"
done
export DOMAIN_RE

# Collect input files
INPUTS=()
for arg in "$@"; do
  if [ -d "$arg" ]; then
    if [ "$RECURSE" -eq 1 ]; then
      while IFS= read -r -d '' f; do INPUTS+=("$f"); done \
        < <(find "$arg" -type f -iname '*.epub' ! -iname '*.clean.epub' -print0)
    else
      while IFS= read -r -d '' f; do INPUTS+=("$f"); done \
        < <(find "$arg" -maxdepth 1 -type f -iname '*.epub' ! -iname '*.clean.epub' -print0)
    fi
  else
    INPUTS+=("$arg")
  fi
done

[ "${#INPUTS[@]}" -ge 1 ] || { echo "No .epub files found." >&2; exit 1; }
[ -z "$OUTDIR" ] || mkdir -p "$OUTDIR"

# Perl cleaner for one HTML/XHTML page. Prints counts to stderr as "key=n".
read -r -d '' PAGE_PERL <<'PERL'
undef $/;
my $re  = $ENV{DOMAIN_RE};
my $txt = <STDIN>;
my ($footers, $scripts) = (0, 0);

# <div ...><p>...watermark...</p></div> wrapper first, then a bare <p>.
$footers += ($txt =~ s{<div\b[^>]*>\s*<p\b[^>]*>(?:(?!</?p\b|</?div\b).)*?(?:$re)(?:(?!</?p\b|</?div\b).)*?</p>\s*</div>}{}gis);
$footers += ($txt =~ s{<p\b[^>]*>(?:(?!</?p\b|</?div\b).)*?(?:$re)(?:(?!</?p\b|</?div\b).)*?</p>}{}gis);
# Any leftover link pointing at the watermark domain.
$footers += ($txt =~ s{<a\b[^>]*(?:$re)[^>]*>.*?</a>}{}gis);

# Scripts: <script ...>...</script> and self-closing <script .../>
$scripts += ($txt =~ s{<script\b[^>]*>.*?</script\s*>}{}gis);
$scripts += ($txt =~ s{<script\b[^>]*/>}{}gis);

print $txt;
print STDERR "footers=$footers scripts=$scripts\n";
PERL

clean_one() {
  local src="$1"
  local base dir out tmp work

  [ -f "$src" ] || { echo "SKIP  $src (not a file)"; return 1; }
  case "$src" in *.[eE][pP][uU][bB]) ;; *) echo "SKIP  $src (not .epub)"; return 1 ;; esac

  base=$(basename "$src"); base="${base%.*}"
  dir=$(cd "${OUTDIR:-$(dirname "$src")}" && pwd) || return 1
  out="$dir/$base.clean.epub"

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/epubclean.XXXXXX") || return 1
  work="$tmp/x"
  mkdir -p "$work"
  trap 'rm -rf "$tmp"' RETURN

  if ! unzip -q -o "$src" -d "$work" 2>"$tmp/unzip.err"; then
    echo "FAIL  $src (cannot unzip: $(head -n1 "$tmp/unzip.err"))"
    return 1
  fi

  local removed_files=0 footers=0 scripts=0 manifest_fix=0
  local -a removed_list=()

  # --- 1+3: delete watermark-named files and risky file types -------------
  while IFS= read -r -d '' f; do
    rel="${f#"$work"/}"
    [ "$rel" = "mimetype" ] && continue
    name=$(basename "$rel")
    if printf '%s' "$name" | grep -Eiq "$DOMAIN_RE" \
       || printf '%s' "$rel" | grep -Eiq "$BAD_EXT_REGEX"; then
      removed_list+=("$rel")
      [ "$DRY" -eq 1 ] || rm -f -- "$f"
      removed_files=$((removed_files + 1))
    fi
  done < <(find "$work" -type f -print0)

  # Root-level extensionless junk files (not mimetype) that contain a domain.
  while IFS= read -r -d '' f; do
    rel="${f#"$work"/}"
    [ "$rel" = "mimetype" ] && continue
    case "$rel" in */*|*.*) continue ;; esac
    if grep -Eiq "$DOMAIN_RE" "$f" 2>/dev/null; then
      removed_list+=("$rel")
      [ "$DRY" -eq 1 ] || rm -f -- "$f"
      removed_files=$((removed_files + 1))
    fi
  done < <(find "$work" -maxdepth 1 -type f -print0)

  # --- 2+3: clean the pages -----------------------------------------------
  while IFS= read -r -d '' f; do
    if [ "$DRY" -eq 1 ]; then
      counts=$(perl -e "$PAGE_PERL" <"$f" 2>&1 >/dev/null)
    else
      counts=$(perl -e "$PAGE_PERL" <"$f" 2>&1 >"$f.new")
      mv -f -- "$f.new" "$f"
    fi
    n_f=$(printf '%s' "$counts" | sed -n 's/.*footers=\([0-9]*\).*/\1/p')
    n_s=$(printf '%s' "$counts" | sed -n 's/.*scripts=\([0-9]*\).*/\1/p')
    footers=$((footers + ${n_f:-0}))
    scripts=$((scripts + ${n_s:-0}))
  done < <(find "$work" -type f \( -iname '*.xhtml' -o -iname '*.html' -o -iname '*.htm' \) -print0)

  # --- drop manifest/spine entries for files that no longer exist ---------
  if [ "$DRY" -eq 0 ] && [ "${#removed_list[@]}" -gt 0 ]; then
    while IFS= read -r -d '' opf; do
      for rel in "${removed_list[@]}"; do
        b=$(basename "$rel")
        before=$(grep -c '<item ' "$opf" 2>/dev/null || true)
        RMNAME="$b" perl -0777 -i -pe '
          my $n = quotemeta($ENV{RMNAME});
          s{<item\b[^>]*href="[^"]*$n"[^>]*/>\s*}{}gis;
          s{<item\b[^>]*href="[^"]*$n"[^>]*>.*?</item>\s*}{}gis;
        ' "$opf"
        after=$(grep -c '<item ' "$opf" 2>/dev/null || true)
        [ "$after" -lt "$before" ] && manifest_fix=$((manifest_fix + 1))
      done
    done < <(find "$work" -type f -iname '*.opf' -print0)
  fi

  # --- report on anything still mentioning a watermark domain -------------
  local leftover
  leftover=$(grep -rIl -E -i "$DOMAIN_RE" "$work" 2>/dev/null | sed "s|^$work/||" | head -n 5)

  if [ "$DRY" -eq 1 ]; then
    echo "DRY   $src"
    for r in "${removed_list[@]:-}"; do [ -n "$r" ] && echo "        would delete file: $r"; done
    echo "        would remove $footers watermark block(s) and $scripts script tag(s)"
    return 0
  fi

  # Prune folders left empty by the deletions.
  find "$work" -mindepth 1 -type d -empty -delete 2>/dev/null

  # --- 4: re-zip (mimetype first, stored; everything else deflated) -------
  if [ ! -f "$work/mimetype" ]; then
    printf 'application/epub+zip' >"$work/mimetype"
  fi
  rm -f "$out"
  (
    cd "$work" || exit 1
    zip -X -0 -q "$out.tmp.zip" mimetype
    zip -X -r -9 -q "$out.tmp.zip" . -x mimetype
  ) || { echo "FAIL  $src (zip failed)"; rm -f "$out.tmp.zip"; return 1; }
  mv -f "$out.tmp.zip" "$out"

  if ! unzip -tq "$out" >/dev/null 2>&1; then
    echo "FAIL  $src (output archive failed its integrity test)"
    rm -f "$out"
    return 1
  fi
  if [ "$(unzip -p "$out" mimetype 2>/dev/null)" != "application/epub+zip" ]; then
    echo "FAIL  $src (output mimetype check failed)"
    rm -f "$out"
    return 1
  fi

  local sz_in sz_out
  sz_in=$(wc -c <"$src"); sz_out=$(wc -c <"$out")
  echo "OK    $src"
  echo "        -> $out  ($sz_in -> $sz_out bytes)"
  echo "        files deleted: $removed_files, watermark blocks removed: $footers, script tags removed: $scripts, manifest entries fixed: $manifest_fix"
  for r in "${removed_list[@]:-}"; do [ -n "$r" ] && echo "        deleted: $r"; done
  if [ -n "$leftover" ]; then
    echo "        note: these files still mention a watermark domain: $(echo "$leftover" | tr '\n' ' ')"
  fi
  return 0
}

fail=0
for f in "${INPUTS[@]}"; do
  clean_one "$f" || fail=$((fail + 1))
done

[ "$fail" -eq 0 ] || { echo "$fail file(s) failed." >&2; exit 1; }
