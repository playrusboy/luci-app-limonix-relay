#!/bin/sh

echo "1. Создание конфига WARP Relay..."
if [ ! -f /etc/config/warp_relay ]; then
    cat << 'EOF' > /etc/config/warp_relay
config relay 'config'
	option enabled '1'
	option url ''
	option delay '15'
	option interface 'wan'
EOF
fi

echo "2. Создание скрипта активации и hotplug-хука..."
cat << 'EOF' > /usr/bin/warp-relay-activate.sh
#!/bin/sh

ENABLED=$(uci -q get warp_relay.config.enabled)
URL=$(uci -q get warp_relay.config.url)
DELAY=$(uci -q get warp_relay.config.delay)
[ -z "$DELAY" ] && DELAY=0

[ "$ENABLED" = "1" ] || exit 0
if [ -z "$URL" ]; then
    logger -t warp-relay "Activation URL is not set"
    exit 1
fi

if [ "$1" = "hotplug" ] && [ "$DELAY" -gt 0 ] 2>/dev/null; then
    logger -t warp-relay "Waiting ${DELAY}s before activation..."
    sleep "$DELAY"
fi

if uclient-fetch -q -T 15 -O /dev/null "$URL"; then
    logger -t warp-relay "Activation request sent successfully"
    exit 0
else
    logger -t warp-relay "Activation request failed"
    exit 1
fi
EOF
chmod +x /usr/bin/warp-relay-activate.sh

cat << 'EOF' > /etc/hotplug.d/iface/99-warp-relay
#!/bin/sh
[ "$ACTION" = "ifup" ] || exit 0

TARGET_IFACE=$(uci -q get warp_relay.config.interface)
[ -z "$TARGET_IFACE" ] && TARGET_IFACE="wan"
[ "$INTERFACE" = "$TARGET_IFACE" ] || exit 0

/usr/bin/warp-relay-activate.sh hotplug &
EOF
chmod +x /etc/hotplug.d/iface/99-warp-relay

echo "3. Создание меню и страницы LuCI..."
mkdir -p /usr/share/luci/menu.d /usr/share/rpcd/acl.d /www/luci-static/resources/view/warp_relay

cat << 'EOF' > /usr/share/luci/menu.d/luci-app-warp-relay.json
{
	"admin/services/warp_relay": {
		"title": "WARP Relay",
		"order": 95,
		"action": {
			"type": "view",
			"path": "warp_relay/relay"
		},
		"depends": {
			"acl": [ "luci-app-warp-relay" ],
			"uci": { "warp_relay": true }
		}
	}
}
EOF

cat << 'EOF' > /usr/share/rpcd/acl.d/luci-app-warp-relay.json
{
	"luci-app-warp-relay": {
		"description": "Access to WARP Relay activation settings",
		"read": {
			"uci": [ "warp_relay" ],
			"file": {
				"/usr/bin/warp-relay-activate.sh": [ "exec" ]
			}
		},
		"write": {
			"uci": [ "warp_relay" ],
			"file": {
				"/usr/bin/warp-relay-activate.sh": [ "exec" ]
			}
		}
	}
}
EOF

cat << 'EOF' > /www/luci-static/resources/view/warp_relay/relay.js
'use strict';
'require view';
'require form';
'require fs';
'require ui';
'require uci';

return view.extend({
	load: function() {
		return uci.load('warp_relay');
	},

	render: function() {
		var m, s, o;

		m = new form.Map('warp_relay', _('WARP Relay — Автоактивация'),
			_('Автоматическая отправка запроса активации при поднятии WAN-интерфейса.'));

		s = m.section(form.NamedSection, 'config', 'relay', _('Основные настройки'));
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', _('Включить автоактивацию'));
		o.rmempty = false;

		o = s.option(form.Value, 'url', _('Ссылка активации (URL)'),
			_('Вставьте вашу персональную ссылку (например, https://llimonix.pw...)'));
		o.placeholder = 'https://llimonix.pw...';
		o.rmempty = false;

		o = s.option(form.Value, 'interface', _('Интерфейс WAN'));
		o.default = 'wan';
		o.placeholder = 'wan';

		o = s.option(form.Value, 'delay', _('Задержка после поднятия сети (сек)'));
		o.datatype = 'uinteger';
		o.default = '15';

		o = s.option(form.Button, '_activate_now', _('Ручная проверка'));
		o.inputtitle = _('Активировать сейчас');
		o.inputstyle = 'apply';
		o.onclick = function() {
			return fs.exec('/usr/bin/warp-relay-activate.sh').then(function(res) {
				if (res.code === 0) {
					ui.addNotification(null, E('p', _('Запрос активации успешно отправлен!')), 'info');
				} else {
					ui.addNotification(null, E('p', _('Ошибка отправки запроса. Проверьте ссылку и подключение к интернету.')), 'error');
				}
			});
		};

		return m.render();
	}
});
EOF

echo "4. Сохранение в sysupgrade и перезапуск LuCI..."
for item in \
    /etc/config/warp_relay \
    /usr/bin/warp-relay-activate.sh \
    /etc/hotplug.d/iface/99-warp-relay \
    /usr/share/luci/menu.d/luci-app-warp-relay.json \
    /usr/share/rpcd/acl.d/luci-app-warp-relay.json \
    /www/luci-static/resources/view/warp_relay/
do
    grep -qF "$item" /etc/sysupgrade.conf 2>/dev/null || echo "$item" >> /etc/sysupgrade.conf
done

rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/*
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
echo "Готово! Откройте Службы -> WARP Relay (обновите страницу Ctrl+F5)."
