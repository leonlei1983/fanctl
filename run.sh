#!/bin/bash
# fanctl 統一入口：build | test | package | status | logs | install | uninstall（後兩者要 sudo）
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
LABEL=dev.leilab.fanctl
BIN=/Library/PrivilegedHelperTools/dev.leilab.fanctld
PLIST=/Library/LaunchDaemons/$LABEL.plist
APP=/Applications/FanCtl.app
MENU=/Library/LaunchAgents/$LABEL.menu.plist
MFC="/Applications/Macs Fan Control.app/Contents/MacOS/Macs Fan Control"

need_root() { [ "$(id -u)" = 0 ] || { echo "請用：sudo $PWD/run.sh $1"; exit 1; }; }
stop_all() {
  launchctl bootout "gui/$(stat -f %u /dev/console)/$LABEL.menu" 2>/dev/null || true
  launchctl bootout "system/$LABEL" 2>/dev/null || true      # 送 SIGTERM，服務會先交還風扇
  for _ in 1 2 3 4 5 6 7 8 9 10; do launchctl print "system/$LABEL" >/dev/null 2>&1 || return 0; sleep 1; done
  echo "舊的背景服務停不下來"; exit 1
}

case "${1:-}" in
build)
  mkdir -p build/FanCtl.app/Contents/MacOS build/FanCtl.app/Contents/Resources
  T="arm64-apple-macos14.0"      # 不指定的話只能在編譯機同版或更新的 macOS 執行
  clang -target $T -O2 -Wall -Wextra -Werror -c src/smc.c -o build/smc.o
  swiftc -target $T -O -import-objc-header src/smc.h src/{main,Control,Status,Hardware}.swift build/smc.o -framework IOKit -o build/fanctld
  swiftc -target $T -O app/main.swift src/Status.swift -o build/FanCtl.app/Contents/MacOS/FanCtl
  cp deploy/Info.plist build/FanCtl.app/Contents/; cp deploy/AppIcon.icns build/FanCtl.app/Contents/Resources/
  codesign --force -s - build/FanCtl.app
  echo "編譯完成" ;;
test)
  mkdir -p build; swiftc src/Control.swift tests/main.swift -o build/tests; build/tests ;;
package)
  "$0" build
  NAME="fanctl-${VERSION:-dev}-macos-arm64"
  rm -rf build/dist "build/$NAME"; mkdir -p build/dist "build/$NAME/build"
  cp -R build/fanctld build/FanCtl.app "build/$NAME/build/"
  cp -R deploy run.sh README.md LICENSE "build/$NAME/"
  ditto -c -k --norsrc --noextattr --keepParent "build/$NAME" "build/dist/$NAME.zip"
  (cd build/dist && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256" && cat "$NAME.zip.sha256") ;;
status) build/fanctld status ;;
logs) tail -n "${2:-30}" /Library/Logs/fanctl.log ;;
install)
  need_root install
  [ -x build/fanctld ] && [ -d build/FanCtl.app ] || { echo "請先執行（不用 sudo）：$PWD/run.sh build"; exit 1; }
  if pgrep -f "$MFC" >/dev/null; then echo "請先從選單列結束 Macs Fan Control，再執行一次"; exit 1; fi
  stop_all
  echo "寫入測試：風扇會加速幾秒…"
  if ! build/fanctld selftest; then
    if [ -f "$PLIST" ]; then
      launchctl bootstrap system "$PLIST" && echo "測試沒過，沒有更新；原本的版本已重新啟動"
    else echo "測試沒過，沒有安裝任何東西"; fi
    exit 1
  fi
  trap 'echo "❌ 安裝沒有完成。請執行 sudo $PWD/run.sh uninstall 清掉，再重試"' ERR
  install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
  install -o root -g wheel -m 755 build/fanctld "$BIN"
  install -o root -g wheel -m 644 deploy/$LABEL.plist "$PLIST"
  rm -rf "$APP"; cp -R build/FanCtl.app "$APP"; chown -R root:wheel "$APP"
  install -o root -g wheel -m 644 deploy/$LABEL.menu.plist "$MENU"
  launchctl bootstrap system "$PLIST"
  launchctl bootstrap "gui/$(stat -f %u /dev/console)" "$MENU" || echo "選單列圖示下次登入才會出現"
  sleep 6
  "$BIN" status && echo "✅ 安裝完成" ;;
uninstall)
  need_root uninstall
  stop_all
  if [ -x "$BIN" ]; then B="$BIN"; else B=build/fanctld; fi
  MSG="已移除，風扇由 macOS 控制"
  "$B" auto || MSG="已移除，但交還風扇失敗，請重新開機讓 macOS 接手"
  rm -f "$BIN" "$PLIST" "$MENU" /var/run/$LABEL.sock /Library/Logs/fanctl.log; rm -rf "$APP"
  echo "$MSG" ;;
*) echo "用法：$0 build|test|package|status|logs|install|uninstall"; exit 64 ;;
esac
