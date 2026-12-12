#!/usr/bin/env bash
set -euo pipefail

# Install omarchy-llama-swap into ~/.config/omarchy/plugins/samu2kdotcom.llama-swap
# and add it to the right section of the Omarchy bar.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="samu2kdotcom.llama-swap"
DEST="${HOME}/.config/omarchy/plugins/${PLUGIN_ID}"

mkdir -p "${HOME}/.config/omarchy/plugins"

if [[ -e "${DEST}" || -L "${DEST}" ]]; then
  echo "Updating existing plugin link/directory at ${DEST}..."
  rm -rf "${DEST}"
fi

ln -s "${REPO_DIR}" "${DEST}"
echo "Linked ${DEST} -> ${REPO_DIR}"

if command -v omarchy >/dev/null 2>&1; then
  omarchy plugin validate "${DEST}"
  omarchy bar put "${PLUGIN_ID}" --section right
  echo "Done: ${PLUGIN_ID} is now on your Omarchy bar!"
else
  echo "Note: 'omarchy' CLI not found in PATH; add '${PLUGIN_ID}' to your bar manually."
fi
