# LuCI WARP Relay (OpenWrt 25+)

Веб-интерфейс LuCI для автоматической активации **WARP Relay** при подключении или переподключении `wan`-интерфейса на OpenWrt.

## Установка
Выполните в SSH-терминале роутера:

```sh
uclient-fetch -O - "[https://githubusercontent.com](https://raw.githubusercontent.com/playrusboy/luci-app-limonix-relay/refs/heads/main/install.sh)" | sh
```
После установки обновите страницу роутера (`Ctrl + F5`), перейдите в **Службы → WARP Relay**, вставьте вашу ссылку активации и нажмите **Сохранить и применить**.

## Удаление
```sh
uclient-fetch -O - "[https://githubusercontent.com](https://raw.githubusercontent.com/playrusboy/luci-app-limonix-relay/refs/heads/main/uninstall.sh)" | sh
```
