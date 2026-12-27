# F5Microphone

单按 MacBook 键盘上的 **F5（麦克风键）**，让系统默认麦克风静音。再按一次，恢复收音。屏幕下方会短暂显示红色斜杠麦克风或绿色麦克风，方便确认当前状态。

这是一个使用 Swift 编写的 macOS 小工具，依赖系统自带的框架，登录时自动启动。

## 使用条件

- MacBook 内建键盘的 F5 键带有麦克风图标，顶排按键使用默认的系统功能。
- 默认输入设备支持系统静音。可在「系统设置 → 声音 → 输入」中查看当前设备。
- 安装了 Xcode 或 Xcode 命令行工具，包含 Swift 5.9 或更高版本。

项目的最低构建目标是 macOS 13。实际验证环境为搭载 Apple 芯片的 MacBook Air，运行 macOS 26.7.3。其他型号和系统版本的兼容性需要实测。

**静音范围**仅限按键时的系统默认输入设备。单独选择其他麦克风的应用仍可能收音。换用耳机或其他麦克风后，请重新检查当前设备的状态。系统听写等功能也可能临时解除软件静音。

## 安装和更新

在项目根目录运行以下命令。用普通登录账户执行即可。

```bash
./scripts/setup.sh install
```

脚本会编译程序，检查当前麦克风和键盘映射，再为本地账户安装并启动登录项。更新时重新运行同一条命令。

安装后，F5 原来的听写功能会改为麦克风开关。程序用 macOS 自带的 `hidutil` 将听写键映射为 F13，再注册 F13 作为全局快捷键。请预留 F13 给这个工具使用。

安装位置

- 程序位于 `~/Library/Application Support/F5Microphone/F5Microphone`。
- 登录项位于 `~/Library/LaunchAgents/local.f5-microphone.plist`。

如果 F5 没有反应，请检查「系统设置 → 通用 → 登录项与扩展」中的 F5Microphone 是否允许在后台运行，以及 F13 是否已被其他快捷键占用。

## 编译和检查

如果只想检查设备支持情况，可以直接编译并运行以下两个只读命令。

```bash
swift build -c release
./.build/release/F5Microphone --check
./.build/release/F5Microphone --status
```

`--check` 检查默认麦克风的静音开关及内建键盘的映射冲突。`--status` 输出 `muted`（已静音）或 `unmuted`（未静音）。

程序通过 Core Audio 读取和切换输入设备的静音状态，保留输入音量。它只读取音频设备属性，不录制音频。

## 卸载

如果希望继续收音，请先确认麦克风已恢复，再在项目根目录运行以下命令。

```bash
./scripts/setup.sh uninstall
```

脚本会停止并移除登录项，撤销听写键到 F13 的映射，并删除程序文件。其他按键映射会保留。

## 许可证

[MIT](LICENSE)
