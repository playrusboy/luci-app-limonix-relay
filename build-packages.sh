#!/bin/sh
set -e

PKG_NAME="luci-app-limonix-relay"
VERSION="${1:-2.0.0-r1}"
OUT_DIR="dist"
BUILD_DIR="/tmp/pkg_build"

rm -rf "$OUT_DIR" "$BUILD_DIR"
mkdir -p "$OUT_DIR" "$BUILD_DIR/root" "$BUILD_DIR/control" "$BUILD_DIR/bin"

# 1. Заранее создаем все директории пакета и заглушки для утилит роутера
mkdir -p "$BUILD_DIR/root/etc/config" \
         "$BUILD_DIR/root/etc/hotplug.d/iface" \
         "$BUILD_DIR/root/etc/init.d" \
         "$BUILD_DIR/root/usr/bin" \
         "$BUILD_DIR/root/usr/share/ucitrack" \
         "$BUILD_DIR/root/usr/share/luci/menu.d" \
         "$BUILD_DIR/root/usr/share/rpcd/acl.d" \
         "$BUILD_DIR/root/www/luci-static/resources/view/limonix_relay" \
         "$BUILD_DIR/root/www/luci-static/resources/view/warp_relay"

touch "$BUILD_DIR/root/etc/sysupgrade.conf"

printf '#!/bin/sh\nexit 0\n' > "$BUILD_DIR/bin/uci"
printf '#!/bin/sh\nexit 0\n' > "$BUILD_DIR/bin/logger"
printf '#!/bin/sh\nexit 0\n' > "$BUILD_DIR/bin/uclient-fetch"
chmod +x "$BUILD_DIR/bin/"*

# 2. Извлекаем файлы из install.sh во временную корневую папку пакета
sed -E "
  s| /etc/| $BUILD_DIR/root/etc/|g;
  s| /usr/| $BUILD_DIR/root/usr/|g;
  s| /www/| $BUILD_DIR/root/www/|g;
  s|>/etc/|>$BUILD_DIR/root/etc/|g;
  s|>/usr/|>$BUILD_DIR/root/usr/|g;
  s|>/www/|>$BUILD_DIR/root/www/|g;
  s|mkdir -p /|mkdir -p $BUILD_DIR/root/|g;
  s|\"/etc/|\"$BUILD_DIR/root/etc/|g;
  s|\"/usr/|\"$BUILD_DIR/root/usr/|g;
  s|\"/www/|\"$BUILD_DIR/root/www/|g;
  s|^($BUILD_DIR/root)?/etc/init\.d/.*|true|g;
  s|^rm -rf /tmp/luci-.*|true|g;
" install.sh > "$BUILD_DIR/extract.sh"

PATH="$BUILD_DIR/bin:$PATH" sh "$BUILD_DIR/extract.sh"

# Удаляем пустые папки и временные файлы из образа пакета (конфиг создается в postinst)
rm -f "$BUILD_DIR/root/etc/config/limonix_relay" \
      "$BUILD_DIR/root/etc/config/warp_relay" \
      "$BUILD_DIR/root/etc/sysupgrade.conf"
rmdir "$BUILD_DIR/root/etc/config" 2>/dev/null || true
rmdir "$BUILD_DIR/root/www/luci-static/resources/view/limonix_relay" 2>/dev/null || true
rmdir "$BUILD_DIR/root/www/luci-static/resources/view/warp_relay" 2>/dev/null || true

# 3. Скрипт настройки после установки (postinst)
cat << 'EOF' > "$BUILD_DIR/control/postinst"
#!/bin/sh
[ -n "${IPKG_INSTROOT}" ] && exit 0

if [ ! -f /etc/config/limonix_relay ]; then
    cat << 'CFG' > /etc/config/limonix_relay
config relay 'config'
	option enabled '1'
	option interface 'wan'
	option url ''
	option delay '5'
	option retries '3'
CFG
fi

for svc in /etc/init.d/limonix_relay /etc/init.d/warp_relay; do
    if [ -x "$svc" ]; then
        "$svc" enable >/dev/null 2>&1 || true
        "$svc" start >/dev/null 2>&1 || true
    fi
done

rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/*
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
exit 0
EOF
chmod 755 "$BUILD_DIR/control/postinst"

# 4. Скрипт очистки при удалении (prerm)
cat << 'EOF' > "$BUILD_DIR/control/prerm"
#!/bin/sh
[ -n "${IPKG_INSTROOT}" ] && exit 0

for svc in /etc/init.d/limonix_relay /etc/init.d/warp_relay; do
    if [ -x "$svc" ]; then
        "$svc" stop >/dev/null 2>&1 || true
        "$svc" disable >/dev/null 2>&1 || true
    fi
done
rm -f /tmp/limonix_relay* /tmp/warp_relay*
exit 0
EOF
chmod 755 "$BUILD_DIR/control/prerm"

# 5. Генерируем ключ и собираем подписанный .APK (для OpenWrt 25+)
openssl ecparam -name prime256v1 -genkey -noout -out "$BUILD_DIR/private.pem"

apk mkpkg \
  --info "name:$PKG_NAME" \
  --info "version:$VERSION" \
  --info "description:LuCI interface for automatic WARP Relay activation on OpenWrt" \
  --info "arch:noarch" \
  --info "license:MIT" \
  --info "url:https://github.com/playrusboy/luci-app-limonix-relay" \
  --files "$BUILD_DIR/root" \
  --script "post-install:$BUILD_DIR/control/postinst" \
  --script "pre-deinstall:$BUILD_DIR/control/prerm" \
  --sign "$BUILD_DIR/private.pem" \
  --output "$OUT_DIR/${PKG_NAME}-${VERSION}.apk"

# 6. Собираем .IPK (для OpenWrt 22.03 / 23.05 / 24.10)
cat << EOF > "$BUILD_DIR/control/control"
Package: $PKG_NAME
Version: $VERSION
Architecture: all
Maintainer: playrusboy
Section: luci
Priority: optional
Description: LuCI interface for automatic WARP Relay activation on OpenWrt
EOF

echo "2.0" > "$BUILD_DIR/debian-binary"
tar -czf "$BUILD_DIR/control.tar.gz" -C "$BUILD_DIR/control" .
tar -czf "$BUILD_DIR/data.tar.gz" -C "$BUILD_DIR/root" .
tar -czf "$OUT_DIR/${PKG_NAME}_${VERSION}_all.ipk" -C "$BUILD_DIR" debian-binary control.tar.gz data.tar.gz

rm -rf "$BUILD_DIR"
ls -lh "$OUT_DIR/"
