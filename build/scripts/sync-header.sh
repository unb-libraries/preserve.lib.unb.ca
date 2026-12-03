#!/usr/bin/env sh
# Syncs the UNB Libraries site header and footer from the unb_lib_theme repository into
# /app/templates/@unb_lib_theme/includes, where the wrapper templates include them. The
# lib-head.html and lib-foot.html include them by their theme paths.
#
# The theme's templates are Drupal Twig; pywb renders them with Jinja2. The few Drupal-only
# constructs they use are rewritten below, and the result must compile under Jinja2 before
# it replaces the current copy, so a failed or partial download never reaches the site.
set -eu

BRANCH="${UNB_LIB_THEME_BRANCH:-10.x-4.x}"
BASE="https://raw.githubusercontent.com/unb-libraries/unb_lib_theme/${BRANCH}/templates/includes"
FILES="header footer megamenu megamenu-help unb-lib-logo unb-logo"
DEST=/app/templates/@unb_lib_theme/includes

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
new="${tmp}/@unb_lib_theme/includes"
mkdir -p "$new"

for name in $FILES; do
  if ! curl -fsSL --max-time 30 "${BASE}/${name}.html.twig" -o "${tmp}/${name}.raw"; then
    echo "[!] sync-header: could not fetch ${name}.html.twig from ${BRANCH}; keeping the current copy." >&2
    exit 0
  fi
  # Drupal-only Twig -> Jinja2:
  #  - attach_library() is a Drupal function; the wrapper loads those assets itself.
  #  - Twig's "elseif" is "elif" in Jinja2.
  #  - Jinja2 has no date filter; the banner's current date is left for the hours script.
  #  - pywb resolves includes relative to the including template, so the theme's
  #    '@unb_lib_theme/includes/x' includes between these files become plain 'x'.
  sed -E \
    -e "s#(\{% *include +['\"])@unb_lib_theme/includes/#\\1#" \
    -e '/attach_library\(/d' \
    -e 's/\{%(-?) *elseif /{%\1 elif /' \
    -e 's/\{\{ *"now" *\| *date\([^)]*\) *\}\}//' \
    "${tmp}/${name}.raw" > "${new}/${name}.html.twig"
  rm "${tmp}/${name}.raw"
done

# Compile every synced template, resolving includes the way pywb does (see
# pywb.rewrite.templateview.RelEnvironment), from the new copies.
# shellcheck disable=SC2086 # FILES is a list of names.
if ! python - "$tmp" $FILES <<'EOF'
import os
import sys

import jinja2

class RelEnvironment(jinja2.Environment):
    def join_path(self, template, parent):
        return os.path.join(os.path.dirname(parent), template)

env = RelEnvironment(loader=jinja2.FileSystemLoader(sys.argv[1]))
# Rendered, not just loaded, so includes resolve; also with the banner lib-head.html enables.
banner = {'banner_image': 'x', 'banner_classes': ['x'], 'attributes': {'addClass': lambda c: ''}}
for name in sys.argv[2:]:
    for context in ({}, banner):
        env.get_template(f'@unb_lib_theme/includes/{name}.html.twig').render(context)
EOF
then
  echo "[!] sync-header: ${BRANCH} templates do not compile under Jinja2; keeping the current copy." >&2
  exit 0
fi

mkdir -p "$DEST"
for name in $FILES; do
  cp "${new}/${name}.html.twig" "${DEST}/${name}.html.twig.new"
  mv "${DEST}/${name}.html.twig.new" "${DEST}/${name}.html.twig"
done
echo "[i] sync-header: synced ${FILES} from unb_lib_theme ${BRANCH}."
