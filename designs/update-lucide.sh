#!/bin/sh
# Shallow sparse clone of lucide-icons for local icon SVGs.
# Run from test/components/ to create/update .lucide/

cd "$(dirname "$0")"

if [ -d .lucide ]; then
  cd .lucide && git pull
else
  git clone --depth 1 --filter=blob:none --sparse \
    https://github.com/lucide-icons/lucide.git .lucide
  cd .lucide && git sparse-checkout set icons
fi
