#!/bin/sh

set -e

for bin in uci uclient-fetch logger grep sed; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        echo "Ошибка: не найдена обязательная утилита '$bin'"
        exit 1
    fi
done

echo "1. Проверка конфигурации WARP Relay..."
if [ -f /etc/config/warp_relay ]; then
    cp -f /etc/config/warp_relay /tmp/warp_relay.bak
else
    cat << 'EOF' > /etc/config/warp_relay
config relay 'config'
	option enabled '1'
	option url ''
	option delay '15'
	option interface 'wan'
	option retries '3'
EOF
fi

echo "2. Создание скрипта активации с блокировкой и повторами (v2.0)..."
cat << 'EOF' > /usr/bin/warp-relay-activate.sh
#!/bin/sh

TAG="warp-relay"
LOCK_DIR="/tmp/warp-relay.lock"
MODE="${1:-manual}"

# Защита от параллельных запусков
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    OLD_PID=$(cat "$LOCK_DIR/pid" 2>/dev/null)
    if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
        logger -t "$TAG" "Skip ($MODE): another activation process is running (PID $OLD_PID)"
        exit 2
    fi
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR" 2>/dev/null || exit 2
fi
echo $$ > "$LOCK_DIR/pid"
trap 'rm -rf "$LOCK_DIR"' EXIT INT TERM

ENABLED=$(uci -q get warp_relay.config.enabled)
URL=$(uci -q get warp_relay.config.url | tr -d ' \t\r\n')
DELAY=$(uci -q get warp_relay.config.delay)
RETRIES=$(uci -q get warp_relay.config.retries)
IFACE=$(uci -q get warp_relay.config.interface)

[ -z "$DELAY" ] && DELAY=15
[ -z "$RETRIES" ] && RETRIES=3
[ -z "$IFACE" ] && IFACE="wan"

# В режиме hotplug проверяем, включена ли автоактивация
if [ "$MODE" = "hotplug" ] && [ "$ENABLED" != "1" ]; then
    logger -t "$TAG" "Skip (hotplug): auto-activation is disabled"
    exit 0
fi

# Строгая проверка URL (только HTTPS и валидный домен)
if [ -z "$URL" ]; then
    logger -t "$TAG" "ERROR ($MODE): Activation URL is empty"
    exit 1
fi

if ! echo "$URL" | grep -Eq '^https://[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(/.*)?$'; then
    logger -t "$TAG" "ERROR ($MODE): Invalid URL format (must start with https://)"
    exit 1
fi

if [ "$MODE" = "hotplug" ] && [ "$DELAY" -gt 0 ] 2>/dev/null; then
    logger -t "$TAG" "Event ifup on '$IFACE': waiting ${DELAY}s before activation..."
    sleep "$DELAY"
fi

ATTEMPT=1
MAX_ATTEMPTS=$((RETRIES + 1))
[ "$MODE" = "manual" ] && MAX_ATTEMPTS=1

while [ "$ATTEMPT" -le "$MAX_ATTEMPTS" ]; do
    if uclient-fetch -q -T 15 -O /dev/null "$URL" 2>/dev/null; then
        logger -t "$TAG" "OK ($MODE): Activation succeeded on attempt $ATTEMPT/$MAX_ATTEMPTS (iface=$IFACE)"
        exit 0
    fi
    logger -t "$TAG" "WARN ($MODE): Attempt $ATTEMPT/$MAX_ATTEMPTS failed (iface=$IFACE)"
    if [ "$ATTEMPT" -lt "$MAX_ATTEMPTS" ]; then
        sleep 10
    fi
    ATTEMPT=$((ATTEMPT + 1))
done

logger -t "$TAG" "ERROR ($MODE): Activation failed after $MAX_ATTEMPTS attempt(s)"
exit 1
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
echo "3. Создание меню и интерфейса LuCI..."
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
				"/usr/bin/warp-relay-activate.sh": [ "exec" ],
				"/sbin/logread": [ "exec" ]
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
		return Promise.all([
			uci.load('warp_relay'),
			L.resolveDefault(fs.exec('/sbin/logread', ['-e', 'warp-relay']), { code: 1, stdout: '' })
		]);
	},

	render: function(data) {
		var logRaw = (data[1] && data[1].stdout) ? data[1].stdout.trim() : '';
		var logLines = logRaw ? logRaw.split('\n').slice(-5) : [];
		var lastLine = logLines.length > 0 ? logLines[logLines.length - 1] : '';

		var m, s, o;

		m = new form.Map('warp_relay', _('WARP Relay — Автоактивация'),
			_('Автоматическая отправка HTTPS-запроса активации при поднятии WAN-интерфейса после перезагрузки или разрыва связи.'));

		// Секция статуса и диагностики
		var st = m.section(form.NamedSection, 'config', 'relay', _('Статус и журнал'));
		st.anonymous = true;
		var stInfo = st.option(form.DummyValue, '_status');
		stInfo.rawhtml = true;
		stInfo.cfgvalue = function() {
			var badge = '<span style="color:#94a3b8;font-weight:bold;">○ Нет записей об активации в текущем журнале</span>';
			if (lastLine.indexOf('OK ') !== -1) {
				badge = '<span style="color:#22c55e;font-weight:bold;">● Последняя активация выполнена успешно</span>';
			} else if (lastLine.indexOf('ERROR ') !== -1) {
				badge = '<span style="color:#ef4444;font-weight:bold;">▲ Ошибка при последней попытке активации</span>';
			}
			var logsHtml = logLines.length > 0
				? '<pre style="margin-top:8px;padding:8px;border-radius:6px;background:rgba(0,0,0,0.2);font-size:11px;overflow-x:auto;">' + logLines.join('\n') + '</pre>'
				: '';
			return badge + logsHtml;
		};

		// Основные настройки
		s = m.section(form.NamedSection, 'config', 'relay', _('Основные настройки'));
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', _('Включить автоактивацию при подключении WAN'));
		o.rmempty = false;

		o = s.option(form.Value, 'url', _('Ссылка активации (HTTPS URL)'),
			_('Персональная ссылка активации (должна начинаться с https://)'));
		o.placeholder = 'https://llimonix.pw...';
		o.rmempty = false;
		o.validate = function(section_id, value) {
			if (!value || !value.trim()) return _('Укажите ссылку активации');
			if (!/^https:\/\/[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(\/.*)?$/.test(value.trim()))
				return _('Некорректный формат. Ссылка должна начинаться с https:// и содержать доменное имя.');
			return true;
		};

		o = s.option(form.Value, 'interface', _('Отслеживаемый интерфейс'));
		o.default = 'wan';
		o.placeholder = 'wan';

		o = s.option(form.Value, 'delay', _('Задержка после поднятия интерфейса (сек)'));
		o.datatype = 'uinteger';
		o.default = '15';

		o = s.option(form.Value, 'retries', _('Количество повторных попыток при сбое'));
		o.datatype = 'range(0, 10)';
		o.default = '3';

		o = s.option(form.Button, '_activate_now', _('Ручная активация'));
		o.inputtitle = _('Активировать сейчас');
		o.inputstyle = 'apply';
		o.onclick = function() {
			return fs.exec('/usr/bin/warp-relay-activate.sh', ['manual']).then(function(res) {
				if (res.code === 0) {
					ui.addNotification(null, E('p', _('Запрос активации успешно отправлен! Обновите страницу для просмотра лога.')), 'info');
				} else if (res.code === 2) {
					ui.addNotification(null, E('p', _('Процесс активации уже выполняется в фоне.')), 'warning');
				} else {
					ui.addNotification(null, E('p', _('Ошибка активации. Убедитесь, что вы сохранили корректную HTTPS-ссылку перед проверкой.')), 'error');
				}
			});
		};

		return m.render();
	}
});
EOF

echo "4. Сохранение точных путей в sysupgrade и перезапуск LuCI..."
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
/etc/init.d/rpcd reload 2>/dev/null || /etc/init.d/rpcd restart
echo "Готово! Обновите страницу LuCI (Ctrl+F5)."
