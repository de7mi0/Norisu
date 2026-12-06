#!/usr/bin/env bash
#
# Type-checks the two Edge Functions as they are deployed — the generated
# bundled.ts files — with TypeScript, here and in CI.
#
#   ./scripts/typecheck-functions.sh
#
# There is no Deno in this project's tools, and the functions are deployed by
# pasting bundled.ts into the Supabase dashboard, so a typo in the sending code
# used to surface only after a deploy, as a function that would not start. The
# Deno-only parts are stood in for: `Deno.env` / `Deno.serve`, the `jsr:`
# Supabase client (mapped to the same package in node_modules) and `npm:web-push`
# (a declaration of the two calls used). Everything else is checked as written.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

"$root/scripts/build-function-bundle.sh" > /dev/null

for name in send-notifications review-sign-in; do
  sed -e "s#'jsr:@supabase/supabase-js@2'#'@supabase/supabase-js'#" \
      -e "s#'npm:web-push@3'#'./webpush-shim'#" \
      "$root/supabase/functions/$name/bundled.ts" > "$tmp/$name.ts"
done

cat > "$tmp/webpush-shim.ts" <<'TS'
declare const webpush: {
  setVapidDetails(subject: string, publicKey: string, privateKey: string): void;
  sendNotification(
    subscription: { endpoint: string; keys: { p256dh: string; auth: string } },
    payload: string,
    options: Record<string, unknown>,
  ): Promise<unknown>;
};
export default webpush;
TS

cat > "$tmp/deno.d.ts" <<'TS'
declare const Deno: {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): void;
};
TS

cat > "$tmp/tsconfig.json" <<JSON
{
  "compilerOptions": {
    "target": "ES2022", "module": "ESNext", "moduleResolution": "Bundler",
    "strict": true, "noEmit": true, "lib": ["ES2022", "DOM"], "skipLibCheck": true,
    "typeRoots": [], "ignoreDeprecations": "6.0", "baseUrl": "$root",
    "paths": { "@supabase/supabase-js": ["$root/node_modules/@supabase/supabase-js"] }
  },
  "files": ["deno.d.ts", "send-notifications.ts", "review-sign-in.ts"]
}
JSON

npx --prefix "$root" tsc -p "$tmp/tsconfig.json"
echo "Edge Functions type-check clean."
