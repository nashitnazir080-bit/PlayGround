#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
BUILT_DIR="$PROJECT_DIR/dist"
PORT="${PORT:-3000}"
export PORT

# This is a dependency-free static project; public/ is copied as the production build.
/usr/bin/time -p test -f "$PROJECT_DIR/public/index.html"
/usr/bin/time -p rm -rf "$BUILT_DIR"
/usr/bin/time -p mkdir -p "$BUILT_DIR"
/usr/bin/time -p cp -a "$PROJECT_DIR/public/." "$BUILT_DIR/"
/usr/bin/time -p mkdir -p "${OPENCODE_WEB_DIR:?OPENCODE_WEB_DIR must be set}"
/usr/bin/time -p node -e 'const fs=require("node:fs"); const path=require("node:path"); const project=process.argv[1], directory=process.argv[2]; fs.writeFileSync(path.join(process.env.OPENCODE_WEB_DIR,"deployment-output.json"), JSON.stringify({project,directory})+"\n");' "$PROJECT_DIR" "$BUILT_DIR"

# Keep the server in the foreground so the controller can supervise its lifecycle.
/usr/bin/time -p python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILT_DIR"
