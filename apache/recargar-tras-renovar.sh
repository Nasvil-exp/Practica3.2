#!/bin/sh
case "$RENEWED_LINEAGE" in
    /etc/letsencrypt/live/wordpress32.34-206-165-128.nip.io)
        systemctl reload apache2
        ;;
esac
