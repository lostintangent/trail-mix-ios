#!/bin/sh
# Refresh the bundled web reader code from a local Trail Mix checkout with dependencies installed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$1"
revision=$(git rev-parse --short=8 HEAD)
echo 'export { mailColors, schemeOf } from "./src/features/reader/core/colors.ts"; export { parseHex } from "./src/shared/color.ts";' |
  node_modules/.bin/esbuild --bundle --format=iife --global-name=MailColors --target=safari18 \
    --banner:js="// Trail Mix web reader at $revision. See Scripts/reader-colors.sh." \
    --outfile="$root/Sources/Features/Mailbox/Resources/MailColors.js"
