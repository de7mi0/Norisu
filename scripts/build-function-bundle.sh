#!/usr/bin/env bash
#
# Inlines each Edge Function's local modules into its index.ts, producing a
# self-contained bundled.ts that can be pasted into the Supabase dashboard's
# Edge Function editor:
#
#   send-notifications/  message.ts + fcm.ts → bundled.ts
#   review-sign-in/      review.ts            → bundled.ts
#
# The dashboard editor is the only way to deploy without installing the CLI,
# and pasting one file is far less to get wrong than recreating a directory.
# Same idea as build-setup-sql.sh, for the same reason.
#
# Run this after changing anything in supabase/functions/.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# bundle <function> "<local modules, in dependency order>" <title> <tests that cover them>
bundle() {
  local name="$1" modules="$2" title="$3" test="$4"
  local module
  local dir="$root/supabase/functions/$name"
  local out="$dir/bundled.ts"

  {
    cat <<HEADER
// Saloni — $title, as one file.
//
// GENERATED FILE. Do not edit directly: it is built from index.ts and
// $modules by scripts/build-function-bundle.sh. Edit those and regenerate.
//
// This exists for one reason: the Supabase dashboard's function editor is the
// only way to deploy without installing the CLI, and one file is much less to
// get wrong than recreating a directory. Paste the whole thing in and deploy.
//
// If you use the CLI instead, deploy the directory rather than this file —
// index.ts and $modules are the originals, and the local modules are
// what $test actually test.

HEADER

    # The external imports first. ES modules hoist them wherever they appear,
    # but a file whose imports turn up two hundred lines down reads like a
    # mistake.
    grep -E "^import .*from '(jsr|npm):" "$dir/index.ts"
    printf '\n'

    # Then the local modules, in order, minus their imports of each other: in
    # one file they are already in scope.
    for module in $modules; do
      grep -vE "^import " "$dir/$module"
      printf '\n'
    done

    # Then index.ts, minus every import: the external ones are hoisted above
    # and the local ones are satisfied by the modules now sitting in this file.
    grep -vE "^import " "$dir/index.ts"
  } > "$out"

  echo "Wrote $out ($(wc -l < "$out") lines)"
}

bundle send-notifications 'message.ts fcm.ts' 'the notification worker' 'scripts/test-notification-text.mjs and scripts/test-fcm.mjs'
bundle review-sign-in review.ts "the app-store reviewers' sign-in" scripts/test-review-sign-in.mjs
