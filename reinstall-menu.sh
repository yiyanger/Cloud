#!/bin/sh
# ============================================================
#  reinstall-menu.sh
#  bin456789/reinstall 的交互式外壳 —— 让它像 haoduck/dd 一样好用
# ------------------------------------------------------------
#  设计原则：
#    1. 底层永远是官方源 + 官方安装器，不碰任何第三方预制镜像
#    2. 只包装"高频路径"，原版的上千个参数原样保留，随时可透传
#    3. TLS 正常校验，不使用 -k
#    4. 执行前强制输入 yes，杜绝回车误操作清盘
# ------------------------------------------------------------
#  用法：
#    sh reinstall-menu.sh                          进入菜单
#    sh reinstall-menu.sh debian 13 --password x   直接透传给 reinstall.sh
#    MENU_DRYRUN=1 sh reinstall-menu.sh            只打印命令不执行（先验证）
#    MENU_SRC=cn sh reinstall-menu.sh              改用国内镜像下载 reinstall.sh
#    RS=/path/to/reinstall.sh sh reinstall-menu.sh 复用已有的脚本副本
# ============================================================

MENU_VER=2026.12.06
RS=${RS:-/root/reinstall.sh}
DRYRUN=${MENU_DRYRUN:-0}
SELF=$(basename "$0")

# ---------- 配色 ----------
if [ -t 1 ]; then
    C_G=$(printf '\033[32m'); C_Y=$(printf '\033[33m')
    C_R=$(printf '\033[31m'); C_B=$(printf '\033[36m')
    C_D=$(printf '\033[90m'); C_N=$(printf '\033[0m')
else
    C_G=; C_Y=; C_R=; C_B=; C_D=; C_N=
fi

msg()  { printf '%s==>%s %s\n' "$C_G" "$C_N" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_Y" "$C_N" "$*"; }
die()  { printf '%s[x]%s %s\n' "$C_R" "$C_N" "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---------- 前置检查 ----------
need_root() {
    [ "$(id -u)" = 0 ] || die "必须用 root 运行：sudo sh $SELF"
}

# ---------- 下载 reinstall.sh（多源回退） ----------
# MENU_SRC=github  只用 GitHub 系（raw / ghproxy / jsDelivr），默认，GitHub 直连优先
# MENU_SRC=cn      国内镜像优先（cnb.cool / fastly），适合大陆机器
# 无论哪种，失败都会自动回退到另一组
dl_reinstall() {
    if [ -s "$RS" ] && grep -q 'SCRIPT_VERSION' "$RS" 2>/dev/null; then
        msg "复用已存在的 $RS（要重新下载请删除它，或选菜单 13）"
        return 0
    fi

    have curl || have wget || die "需要 curl 或 wget，请先安装"

    srcs_github='
https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh
https://ghproxy.net/https://raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh
https://cdn.jsdelivr.net/gh/bin456789/reinstall@main/reinstall.sh
'
    srcs_cn='
https://cnb.cool/bin456789/reinstall/-/git/raw/main/reinstall.sh
https://fastly.jsdelivr.net/gh/bin456789/reinstall@main/reinstall.sh
'

    case "$(printf '%s' "${MENU_SRC:-github}" | tr 'A-Z' 'a-z')" in
        cn) srcs="$srcs_cn $srcs_github" ;;
        *)  srcs="$srcs_github $srcs_cn" ;;
    esac

    printf '  正在获取 reinstall.sh ...\n'
    for u in $srcs; do
        rm -f "$RS.part"
        if have curl; then
            curl -fsSL --connect-timeout 6 -m 60 -o "$RS.part" "$u" 2>/dev/null
        else
            wget -q -T 20 -O "$RS.part" "$u" 2>/dev/null
        fi
        if [ -s "$RS.part" ] && grep -q 'SCRIPT_VERSION' "$RS.part" 2>/dev/null; then
            mv -f "$RS.part" "$RS"
            chmod +x "$RS"
            msg "下载成功"
            printf '    来源：%s\n' "$u"
            printf '    大小：%s 字节\n' "$(wc -c <"$RS" | tr -d ' ')"
            return 0
        fi
        rm -f "$RS.part"
        printf '    %s失败%s %s\n' "$C_D" "$C_N" "$u"
    done
    die "所有源都下载失败。可手动下载 reinstall.sh 放到 $RS 后重跑"
}

# ---------- 环境预检 ----------
show_env() {
    osname=$(sed -n 's/^PRETTY_NAME="\(.*\)"/\1/p' /etc/os-release 2>/dev/null)
    [ -n "$osname" ] || osname=$(uname -s)

    arch=$(uname -m)

    mem=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
    [ -n "$mem" ] || mem=0

    if [ -d /sys/firmware/efi ]; then boot="UEFI"; else boot="BIOS/Legacy"; fi

    virt="裸机/未知"
    if have systemd-detect-virt; then
        v=$(systemd-detect-virt 2>/dev/null)
        [ "$v" = none ] || virt=$v
    fi

    ipv4=$(ip -4 route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' | head -1)

    printf '\n%s──────────────── 环境预检 ────────────────%s\n' "$C_B" "$C_N"
    printf '  当前系统  : %s\n' "$osname"
    printf '  CPU 架构  : %s\n' "$arch"
    printf '  内存      : %s MB\n' "$mem"
    printf '  引导方式  : %s\n' "$boot"
    printf '  虚拟化    : %s\n' "$virt"
    printf '  IPv4      : %s\n' "${ipv4:-未检测到}"
    printf '  磁盘      :\n'
    if have lsblk; then
        lsblk -dno NAME,SIZE,MODEL 2>/dev/null | grep -v loop |
            awk '{printf "    %-8s %-8s %s\n", $1, $2, substr($0, index($0,$3))}'
    else
        printf '    (无 lsblk，跳过)\n'
    fi
    printf '%s─────────────────────────────────────────%s\n' "$C_B" "$C_N"
}

# ---------- 密码 ----------
# 从 /dev/urandom 取 16 字节，映射到去掉了 0 O 1 l I 的字符集
# 用 od + awk 是为了在 dash / busybox / BSD 上都可靠（dd bs=1 在管道里会阻塞）
gen_pass() {
    od -An -N16 -tu1 /dev/urandom 2>/dev/null | awk '
        BEGIN {
            S = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"
            n = length(S)
        }
        {
            for (i = 1; i <= NF; i++)
                printf "%s", substr(S, ($i % n) + 1, 1)
        }
    '
}

# ---------- 版本选择 ----------
pick_ver() {
    name=$1; shift
    printf '\n  请选择 %s 的版本：\n' "$name"
    i=0
    for v in "$@"; do
        i=$((i + 1))
        printf '    %d) %s\n' "$i" "$v"
    done
    printf '    0) 返回\n'
    printf '  输入编号> '
    read -r n || exit 0
    [ -z "$n" ] && return 1
    [ "$n" = 0 ] && return 1
    i=0
    for v in "$@"; do
        i=$((i + 1))
        if [ "$n" = "$i" ]; then VER=$v; return 0; fi
    done
    return 1
}

# ---------- 公共参数（密码 / SSH 端口） ----------
ask_common() {
    printf '\n  登录密码（直接回车 = 自动生成 16 位随机密码）\n  密码> '
    read -r p || exit 0
    if [ -z "$p" ]; then
        PASS=$(gen_pass)
        [ -n "$PASS" ] || die "随机密码生成失败，请手动输入"
        printf '  %s已生成：%s%s\n' "$C_Y" "$PASS" "$C_N"
        printf '  %s请立刻记录，安装过程中不再显示%s\n' "$C_D" "$C_N"
    else
        PASS=$p
    fi

    printf '\n  SSH 端口（回车 = 22）> '
    read -r sp || exit 0
    [ -n "$sp" ] || sp=22
    case "$sp" in
        *[!0-9]*) die "端口必须是数字" ;;
    esac
    PORT=$sp
}

# ---------- 命令预览与确认 ----------
show_cmd() {
    printf '%s  sh %s' "$C_D" "$RS"
    for a in "$@"; do
        case "$a" in
            *' '*) printf ' "%s"' "$a" ;;
            *)     printf ' %s' "$a" ;;
        esac
    done
    printf '%s\n' "$C_N"
}

confirm_and_run() {
    printf '\n%s──────────────── 即将执行 ────────────────%s\n' "$C_B" "$C_N"
    show_cmd "$@"
    printf '%s─────────────────────────────────────────%s\n' "$C_B" "$C_N"
    printf '\n%s  警告：目标磁盘的全部数据将被清空，无法撤销。%s\n' "$C_R" "$C_N"
    printf '%s  建议：VPS 先做快照；物理机确认已备份；记住上面显示的密码。%s\n' "$C_Y" "$C_N"
    printf '\n  确认请输入 yes（其他任意输入即取消）> '
    read -r ok || exit 0
    [ "$ok" = yes ] || { printf '  已取消，未做任何改动。\n'; exit 0; }

    if [ "$DRYRUN" = 1 ]; then
        printf '\n  %s[DRYRUN] 到此为止，未真正执行。%s\n' "$C_Y" "$C_N"
        exit 0
    fi
    exec sh "$RS" "$@"
}

# ---------- Linux / 通用 ----------
run_distro() {
    distro=$1
    shift
    pick_ver "$distro" "$@" || return 1
    ask_common
    # VER 可能含空格（如 "24.04 --minimal"），这里刻意不加引号做分词
    confirm_and_run $distro $VER --password "$PASS" --ssh-port "$PORT"
}

# ---------- Windows ----------
run_windows_iso() {
    img=$1
    printf '\n  语言：1) 简体中文  2) 英文  [默认 1]> '
    read -r lg || exit 0
    if [ "$lg" = 2 ]; then lng=en-us; else lng=zh-cn; fi

    ask_common
    confirm_and_run windows --image-name "$img" --lang "$lng" \
        --password "$PASS" --ssh-port "$PORT"
}

run_windows() {
    if [ "${mem:-0}" -lt 2048 ] 2>/dev/null; then
        warn "当前内存 ${mem} MB，Windows ISO 安装建议 ≥ 2048 MB，低于此值容易失败"
    fi
    printf '\n  请选择 Windows 版本：\n'
    cat <<'EOF'
    1) Windows 11 专业版
    2) Windows 11 企业版
    3) Windows 10 企业版 LTSC 2021
    4) Windows 10 专业版
    5) Windows Server 2025 数据中心版
    6) Windows Server 2022 数据中心版
    7) Windows Server 2019 数据中心版
    8) 自定义 image-name
    0) 返回
EOF
    printf '  输入编号> '
    read -r n || exit 0
    case "$n" in
        1) run_windows_iso "windows 11 pro" ;;
        2) run_windows_iso "windows 11 enterprise" ;;
        3) run_windows_iso "windows 10 enterprise ltsc 2021" ;;
        4) run_windows_iso "windows 10 pro" ;;
        5) run_windows_iso "windows server 2025 datacenter" ;;
        6) run_windows_iso "windows server 2022 datacenter" ;;
        7) run_windows_iso "windows server 2019 datacenter" ;;
        8)
            printf '\n  输入 image-name（例：windows 11 pro / windows server 2022 datacenter）\n  > '
            read -r custom_img || exit 0
            [ -n "$custom_img" ] || return 1
            run_windows_iso "$custom_img"
            ;;
        *) return 1 ;;
    esac
}

# ---------- 完全自定义 ----------
run_custom() {
    printf '\n%s  原版参数语法（完整清单见 https://github.com/bin456789/reinstall）%s\n' "$C_D" "$C_N"
    cat <<'EOF'
  例：
    debian 13 --password mypass --ssh-port 2222
    ubuntu 24.04 --minimal
    windows --image-name "windows 11 pro" --lang zh-cn --password mypass
    dd --img "https://example.com/img.qcow2"
    reset
EOF
    printf '\n  请输入参数（直接回车返回）> '
    read -r line || exit 0
    [ -z "$line" ] && return 1

    printf '\n%s──────────────── 即将执行 ────────────────%s\n' "$C_B" "$C_N"
    printf '%s  sh %s %s%s\n' "$C_D" "$RS" "$line" "$C_N"
    printf '%s─────────────────────────────────────────%s\n' "$C_B" "$C_N"
    printf '\n%s  确认请输入 yes > %s' "$C_R" "$C_N"
    read -r ok || exit 0
    [ "$ok" = yes ] || { printf '  已取消。\n'; return 1; }

    if [ "$DRYRUN" = 1 ]; then
        printf '\n  %s[DRYRUN] 未真正执行。%s\n' "$C_Y" "$C_N"
        exit 0
    fi
    set -f
    eval "set -- $line"
    exec sh "$RS" "$@"
}

# ---------- 其它发行版 ----------
run_other() {
    printf '\n  其它发行版：\n'
    cat <<'EOF'
    1) NixOS 26.11         2) Kali (rolling / last-snapshot)
    3) Arch                4) Gentoo
    5) openEuler (26.09/24.03/22.03/20.03)
    6) Anolis (23/8/7)     7) OpenCloudOS (23/9/8)
    8) 飞牛 fnOS           9) Talos
   10) netboot.xyz        11) AOSC OS
   12) 重置密码 (reset)    0) 返回
EOF
    printf '  输入编号> '
    read -r n || exit 0
    case "$n" in
        1)  run_distro nixos 26.11 ;;
        2)  run_distro kali rolling last-snapshot ;;
        3)  run_distro arch x ;;
        4)  run_distro gentoo x ;;
        5)  run_distro openeuler 26.09 24.03 22.03 20.03 ;;
        6)  run_distro anolis 23 8 7 ;;
        7)  run_distro opencloudos 23 9 8 ;;
        8)  run_distro fnos 1 ;;
        9)  run_distro talos x ;;
        10) run_distro netboot.xyz x ;;
        11) run_distro aosc x ;;
        12) run_distro reset x ;;
        *)  return 1 ;;
    esac
}

# ---------- 主菜单 ----------
main_menu() {
    while :; do
        cat <<EOF

${C_B}════════════════ 系统重装向导 ════════════════${C_N}
  ${C_D}底层：bin456789/reinstall · 官方源 + 官方安装器${C_N}

  ─ Linux ──────────────────────────────
   1) Debian           9 / 10 / 11 / 12 / 13
   2) Ubuntu           18.04 ~ 26.10（可 minimal）
   3) AlmaLinux        8 / 9 / 10
   4) Rocky Linux      8 / 9 / 10
   5) Oracle Linux     8 / 9 / 10
   6) CentOS Stream    9 / 10
   7) Fedora           44 / 45
   8) Alpine           3.22 ~ 3.25
   9) openSUSE         16.0 / 16.1 / Tumbleweed
  10) 其它发行版       NixOS / Kali / Arch / Gentoo / openEuler / Anolis
                       / OpenCloudOS / 飞牛 fnOS / Talos / netboot.xyz

  ─ Windows ────────────────────────────
  11) Windows           11 / 10 / Server 2019-2025

  ─ 高级 ──────────────────────────────
  12) 完全自定义参数    直通 reinstall.sh 原始语法
  13) 重新下载脚本      强制更新 reinstall.sh
   0) 退出
EOF
        printf '\n  选择> '
        read -r c || exit 0
        case "$c" in
            1)  run_distro debian 13 12 11 10 9 ;;
            2)  run_distro ubuntu 26.10 26.04 24.04 22.04 20.04 18.04 "24.04 --minimal" ;;
            3)  run_distro almalinux 10 9 8 ;;
            4)  run_distro rocky 10 9 8 ;;
            5)  run_distro oracle 10 9 8 ;;
            6)  run_distro centos 10 9 ;;
            7)  run_distro fedora 45 44 ;;
            8)  run_distro alpine 3.25 3.24 3.23 3.22 ;;
            9)  run_distro opensuse 16.1 16.0 tumbleweed ;;
            10) run_other ;;
            11) run_windows ;;
            12) run_custom ;;
            13) rm -f "$RS"; dl_reinstall ;;
            0)  printf '  再见。\n'; exit 0 ;;
            *)  warn "无效选项" ;;
        esac
    done
}

# ---------- 入口 ----------
main() {
    # 带参数 = 直接透传，保持原版完全无损
    if [ $# -gt 0 ]; then
        need_root
        dl_reinstall
        if [ "$DRYRUN" = 1 ]; then
            show_cmd "$@"
            exit 0
        fi
        exec sh "$RS" "$@"
    fi

    need_root

    # 管道执行时所有 read 都会立即 EOF，菜单无法工作，先拒绝
    # MENU_ASSUME_TTY=1 仅供自动化测试时绕过
    if [ ! -t 0 ] && [ "${MENU_ASSUME_TTY:-0}" != 1 ]; then
        printf '%s[x]%s stdin 不是终端，无法交互。\n' "$C_R" "$C_N" >&2
        printf '    请不要用 curl | sh 的方式运行，先下载再执行：\n' >&2
        printf '    curl -fsSL <脚本地址> -o reinstall-menu.sh && sh reinstall-menu.sh\n' >&2
        exit 1
    fi

    printf '\n%s  reinstall-menu.sh v%s · 系统重装向导%s\n' "$C_B" "$MENU_VER" "$C_N"
    printf '  %s下载源：%s%s\n' "$C_D" \
        "$(printf '%s' "${MENU_SRC:-github}" | tr 'A-Z' 'a-z')" "$C_N"
    dl_reinstall
    show_env
    main_menu
}

main "$@"
