# AirADB

原生 macOS 热点桥接与无线 ADB 调试工作台（SwiftUI + AppKit，Universal 2）。专为在开启 macOS「互联网共享」将有线网络共享为 Wi-Fi 热点的场景下，快速发现局域网内 Android 手机 / 智能手表并建立稳定无线 ADB 调试而设计。

## 下载与安装

前往 [GitHub Releases](https://github.com/zbytju/AirADB/releases) 下载 Universal 2（Apple Silicon + Intel）安装包：
- `AirADB-v1.0.0-macOS-universal.dmg`（推荐，拖入 `Applications` 即可）
- `AirADB-v1.0.0-macOS-universal.zip`（便携压缩包）

首次启动如 macOS 提示未公证开源软件，请在终端执行：

```bash
xattr -cr /Applications/AirADB.app && open /Applications/AirADB.app
```

> 首次运行弹出「允许访问本地网络」授权提示时请选择**允许**，以保障访问 `bridge100` 热点子网与无线 ADB 端口。

## 核心功能

- **热点桥接状态监控**：实时检测 `bridge100` 网关 IP、子网段、上联网卡、AP 接口与内核 IP 转发状态，一键直达 macOS「系统设置 → 通用 → 共享」。
- **TUN 虚拟网卡路由共存自检**：自动识别 `utun` 虚拟网卡与本地代理守护进程状态，核验热点子网路由是否直通 `bridge100` 而不被劫持。
- **热点接入设备自动发现**：联合解析 `/var/db/dhcpd_leases` 与 `arp -an -i bridge100`，区分在线设备与历史租约，显示主机名、IP、MAC 与 ADB 绑定状态，一键连接 `:5555`。
- **USB 一键转无线 & 免输密码下发热点 Wi-Fi**：支持对已连 USB 的 Android 设备直接下发本机热点 SSID / 密码（密码仅驻留内存，不落盘、不写日志），自动等待获取 IP 并执行 `adb tcpip 5555` + `adb connect`。
- **macOS 本地网络权限异常自愈**：当 `adb connect` 因旧守护进程缺少本地网络权限而返回 `No route to host` 时，自动探测端口连通性并重启 `adb` 服务后重试。
- **防休眠与无线保活**：支持按设备一键切换防休眠策略（`wifi_sleep_policy` / `stay_on_while_plugged_in`），并内置可选的 25 秒轻量无线心跳保活。
- **实时终端日志面板**：完整记录每次网络检测与 ADB 命令执行结果，支持一键复制与清空。

## 从源码构建

需要 macOS 13+、Apple Command Line Tools（无需完整 Xcode）以及已安装的 `adb`（Android platform-tools）。

```bash
chmod +x scripts/build-app.sh

# 运行核心自测 + 本机架构编译并安装运行
./scripts/build-app.sh --test --install --launch

# 构建 Universal 2（arm64 + x86_64）并打包 .dmg / .zip / SHA256SUMS.txt
./scripts/build-app.sh --test --universal --package
```

编译与打包产物位于 `dist/`。

## License

MIT
