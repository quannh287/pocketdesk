#!/bin/sh
# The plugin deletes this flag on startup and opens the panel.
touch /mnt/us/.pocketdesk-launch
exec /mnt/us/koreader/koreader.sh --kual
