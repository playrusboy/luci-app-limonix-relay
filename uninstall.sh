#!/bin/sh

echo "Удаление WARP Relay..."
rm -f /etc/config/warp_relay \
      /usr/bin/warp-relay-activate.sh \
      /etc/hotplug.d/iface/99-warp-relay \
      /usr/share/luci/menu.d/luci-app-warp-relay.json \
      /usr/share/rpcd/acl.d/luci-app-warp-relay.json
rm -rf /www/luci-static/resources/view/warp_relay

if [ -f /etc/sysupgrade.conf ]; then
    sed -i '/warp_relay/d' /etc/sysupgrade.conf
    sed -i '/warp-relay/d' /etc/sysupgrade.conf
fi

rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/*
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
echo "Готово! Модуль WARP Relay удалён."
