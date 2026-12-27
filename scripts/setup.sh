#!/bin/bash
set -euo pipefail

project=$(cd "$(dirname "$0")/.." && pwd -P)
label=local.f5-microphone
domain="gui/$(/usr/bin/id -u)"
service="$domain/$label"
directory="$HOME/Library/Application Support/F5Microphone"
program="$directory/F5Microphone"
agent="$HOME/Library/LaunchAgents/$label.plist"

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

loaded() {
    /bin/launchctl print "$service" >/dev/null 2>&1
}

if [[ $# != 1 || ( $1 != install && $1 != uninstall ) ]]; then
    fail "用法: $0 install | uninstall"
fi
[[ $EUID != 0 ]] || fail "请在当前登录的 Mac 用户下运行。"
[[ ! -L "$directory" && ! -L "$program" && ! -L "$agent" ]] || fail "安装路径包含符号链接，请检查路径。"

# Only update an installation that points to this user's F5Microphone executable.
installed=false
if [[ -e "$program" || -e "$agent" ]] || loaded; then
    [[ -f "$program" && -f "$agent" ]] || fail "安装路径已被占用，或安装文件不完整。"
    [[ $(/usr/bin/plutil -extract Label raw -o - "$agent") == "$label" ]] || fail "登录项名称冲突。"
    [[ $(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$agent") == "$program" ]] || fail "登录项指向了其他程序。"
    installed=true
elif [[ $1 == uninstall ]]; then
    printf '%s\n' "当前用户尚未安装 F5Microphone。"
    exit 0
fi

cd "$project"
/usr/bin/xcrun swift build -c release
build_dir=$(/usr/bin/xcrun swift build -c release --show-bin-path)
built="$build_dir/F5Microphone"

if [[ $1 == uninstall ]]; then
    if loaded; then
        /bin/launchctl bootout "$service"
    fi
    "$built" --restore-key
    /bin/unlink "$agent"
    /bin/unlink "$program"
    /bin/rmdir "$directory" 2>/dev/null || true
    printf '%s\n' "已卸载 F5Microphone，已恢复听写键。"
    exit 0
fi

"$built" --check
/bin/mkdir -p "$directory" "$(dirname "$agent")"
stage=$(/usr/bin/mktemp -d "$directory/.setup.XXXXXXXX")
cleanup() {
    for file in "$stage/F5Microphone" "$stage/previous" "$stage/agent.plist"; do
        if [[ -f "$file" ]]; then /bin/unlink "$file"; fi
    done
    /bin/rmdir "$stage"
}
trap cleanup EXIT

/bin/cp -p "$built" "$stage/F5Microphone"
if [[ $installed == true ]]; then
    /bin/cp -p "$program" "$stage/previous"
else
    /bin/cp "$project/Support/$label.plist" "$stage/agent.plist"
    /usr/bin/plutil -replace ProgramArguments.0 -string "$program" "$stage/agent.plist"
    /usr/bin/plutil -lint "$stage/agent.plist"
fi

start() {
    if loaded; then
        /bin/launchctl kickstart -k "$service"
    else
        /bin/launchctl bootstrap "$domain" "$agent"
    fi
}

# A successful bootstrap can precede a failed hotkey registration.
running() {
    for attempt in {1..20}; do
        /bin/sleep 0.1
        if /bin/launchctl print "$service" 2>/dev/null | /usr/bin/grep -E '^[[:space:]]*state = running$' >/dev/null; then
            return 0
        fi
    done
    return 1
}

if [[ $installed == false ]]; then
    /bin/mv "$stage/agent.plist" "$agent"
fi
/bin/mv -f "$stage/F5Microphone" "$program"
if start && running; then
    printf '%s\n' "F5Microphone 已启动。单按 F5 切换默认麦克风的静音状态。"
    exit 0
fi

if [[ $installed == true ]]; then
    /bin/mv -f "$stage/previous" "$program"
    start
else
    if loaded; then /bin/launchctl bootout "$service"; fi
    /bin/unlink "$agent"
    /bin/unlink "$program"
fi
fail "启动失败，请检查 F13 是否被占用以及系统是否允许后台运行。"
