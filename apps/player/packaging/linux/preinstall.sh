#!/bin/sh
set -eu
defaults=/usr/lib/kinosail/kinosail.defaults
if [ -f "$defaults" ] && grep -qx 'KINOSAIL_MEDIA_DIR=/srv/media' "$defaults" && [ ! -e /etc/kinosail/media.env ]; then
  install -d -m 0755 /etc/kinosail
  printf 'KINOSAIL_MEDIA_DIR=/srv/media\n' >/etc/kinosail/media.env
  chmod 0644 /etc/kinosail/media.env
fi
