#!/bin/sh

echo "1. Удаление файлов модуля WARP Relay..."
if [ -f /etc/config/warp_relay ]; then
    cp -f /etc/config/warp_relay /tmp/warp_relay.backup
    echo "   Резервная копия настроек сохранена в /tmp/warp_relay.backup"
fi

rm -rf /tmp/warp-relay.lock \
       /etc/config/warp_relay \
       /usr/bin/warp-relay-activate.sh \
       /etc/hotplug.d/iface/99-warp-relay \
       /usr/share/luci/menu.d/luci-app-warp-relay.json \
       /usr/share/rpcd/acl.d/luci-app-warp-relay.json \
       /www/luci-static/resources/view/warp_relay

echo "2. Точечная очистка /etc/sysupgrade.conf..."
if [ -f /etc/sysupgrade.conf ]; then
    grep -Fv -e "/etc/config/warp_relay" \
             -e "/usr/bin/warp-relay-activate.sh" \
             -e "/etc/hotplug.d/iface/99-warp-relay" \
             -e "/usr/share/luci/menu.d/luci-app-warp-relay.json" \
             -e "/usr/share/rpcd/acl.d/luci-app-warp-relay.json" \
             -e "/www/luci-static/resources/view/warp_relay/" \
             /etc/sysupgrade.conf > /tmp/sysupgrade.conf.tmp && mv /tmp/sysupgrade.conf.tmp /etc/sysupgrade.conf
fi

echo "3. Обновление кэша LuCI..."
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/*
/etc/init.d/rpcd reload 2>/dev/null || /etc/init.d/rpcd restart

echo "Готово! Модуль WARP Relay полностью удалён."
