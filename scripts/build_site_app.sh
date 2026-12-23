#!/bin/bash
# Builds the public browser version, a made-up mailbox, into build/site
# (~/src/utils/site_app).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
flutter build web --release --no-wasm-dry-run --csp --no-web-resources-cdn \
    --no-source-maps --target lib/main_site.dart \
    --base-href "${SITE_BASE:-/apps/mail-client/}" -o build/site

# --no-source-maps still ships flutter.js.map, and the publisher refuses maps.
find build/site -name '*.map' -delete
