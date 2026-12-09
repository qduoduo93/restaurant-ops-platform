#!/usr/bin/env bash
# 发布前敏感信息扫描（通用版，不含任何项目私有词表）
# 用法：bash scripts/check_sensitive.sh <目录>
#      bash scripts/check_sensitive.sh . --extra patterns.txt
set -uo pipefail

TARGET="${1:-.}"
EXTRA=""
if [[ "${2:-}" == "--extra" && -n "${3:-}" ]]; then EXTRA="$3"; fi

FAIL=0

check () {
  local label="$1"; shift
  local pattern="$1"
  if grep -RInE --exclude-dir=.git --exclude=check_sensitive.sh "$pattern" "$TARGET" >/tmp/_hit 2>/dev/null; then
    echo "✗ $label"
    head -5 /tmp/_hit
    FAIL=1
  fi
}

echo "扫描目录：$TARGET"

check "IPv4 地址（可能是服务器）"        '([0-9]{1,3}\.){3}[0-9]{1,3}'
check "手机号"                          '(^|[^0-9])1[3-9][0-9]{9}([^0-9]|$)'
check "企业微信 / 钉钉 webhook"          'qyapi\.weixin\.qq\.com|oapi\.dingtalk\.com'
check "webhook key"                     'key=[0-9a-fA-F]{8}-'
check "常见密钥前缀"                     'sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}'
check "数据库连接串"                     '(postgres|postgresql|mysql|mongodb)://[^ ]*:[^ ]*@'
check "JWT / Bearer 字面量"              'eyJ[A-Za-z0-9_-]{10,}\.'
check "邮箱"                            '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'

if [[ -n "$EXTRA" && -f "$EXTRA" ]]; then
  echo "附加词表：$EXTRA"
  while IFS= read -r w; do
    [[ -z "$w" || "$w" == \#* ]] && continue
    check "私有词：$w" "$w"
  done < "$EXTRA"
fi

if grep -RInE --exclude-dir=.git --exclude=check_sensitive.sh '[0-9]{3},[0-9]{3}' "$TARGET" >/tmp/_amt 2>/dev/null; then
  echo "⚠ 发现疑似大额数字（人工确认是否真实经营数据）："
  head -10 /tmp/_amt
fi

if [[ "$FAIL" -ne 0 ]]; then
  echo ""
  echo "扫描未通过。规则见 references/07-sharing.md"
  exit 2
fi
echo "✓ 基础扫描通过。仍需人工确认：品牌名、门店名、真实金额、客户名单。"
