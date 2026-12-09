#!/usr/bin/env bash
# 一句话安装：把本技能装到 WorkBuddy 的技能目录
# 用法：
#   curl -fsSL https://raw.githubusercontent.com/qduoduo93/restaurant-ops-platform/main/install.sh | bash
# 或者：
#   bash install.sh
set -euo pipefail

REPO="https://github.com/qduoduo93/restaurant-ops-platform.git"
ZIP="https://github.com/qduoduo93/restaurant-ops-platform/archive/refs/heads/main.zip"
NAME="restaurant-ops-platform"
SKILLS_DIR="${WORKBUDDY_SKILLS:-$HOME/.workbuddy/skills}"
TARGET="$SKILLS_DIR/$NAME"

echo "→ 目标目录：$TARGET"
mkdir -p "$SKILLS_DIR"

if [[ -d "$TARGET/.git" ]]; then
  echo "→ 已存在，尝试更新"
  git -C "$TARGET" pull --ff-only || echo "  更新失败，保留现有版本"
elif [[ -d "$TARGET" ]]; then
  echo "✗ $TARGET 已存在但不是 git 仓库，为避免覆盖你的修改，请手动处理后再装。"
  exit 1
elif command -v git >/dev/null 2>&1; then
  echo "→ git clone"
  git clone --depth 1 "$REPO" "$TARGET"
else
  echo "→ 没有 git，改用 zip"
  tmp="$(mktemp -d)"
  curl -fsSL "$ZIP" -o "$tmp/pkg.zip"
  unzip -q "$tmp/pkg.zip" -d "$tmp"
  mv "$tmp/$NAME-main" "$TARGET"
  rm -rf "$tmp"
fi

# 校验
if [[ ! -f "$TARGET/SKILL.md" ]]; then
  echo "✗ 安装不完整：找不到 SKILL.md"
  exit 1
fi

echo ""
echo "✓ 已安装到 $TARGET"
echo "  技能名：$(grep -m1 '^name:' "$TARGET/SKILL.md" | sed 's/name: *//')"
echo ""
echo "下一步：在 WorkBuddy 里新开一个会话，问「取成率怎么算」验证是否命中。"
echo "若没命中，重启一次 WorkBuddy 让技能列表刷新。"
