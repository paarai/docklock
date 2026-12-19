#!/bin/bash
# 默认不改变用户活动计时; --with-power 额外跑真实 IOPM 断言服务。
# 不运行安装版AX/锁屏/睡眠测试,不安装或发布应用。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
case "${1:-}" in ""|--with-power) ;; *) echo "Usage: bash $0 [--with-power]" >&2; exit 2 ;; esac
if [ "$#" -gt 1 ]; then echo "Too many arguments" >&2; exit 2; fi
bash Tests/VerifyCore.sh
bash Tests/VerifyDiskCleanup.sh
bash Tests/VerifyDeveloperCleanup.sh
bash Tests/VerifyLocalization.sh
PYTHONDONTWRITEBYTECODE=1 python3 Tests/DistributionValidationTests.py
PYTHONDONTWRITEBYTECODE=1 python3 Tests/WebsiteSEOTests.py
PYTHONDONTWRITEBYTECODE=1 python3 Tests/WebsiteGuidesTests.py -v
PYTHONDONTWRITEBYTECODE=1 python3 Tests/WebsiteContractTests.py -v
node Tests/WebsiteThemeTests.cjs
if [ "${1:-}" = --with-power ]; then
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/docklock-awake-tests.XXXXXX")
    printf 'Power evidence directory: %s\n' "$WORK"
    swiftc -parse-as-library -o "$WORK/KeepAwakeTests" Sources/KeepAwake.swift Tests/KeepAwakeTests.swift
    "$WORK/KeepAwakeTests"
else
    echo 'SKIP: real IOPM service test (use --with-power explicitly)'
fi
bash -n build.sh build_dist.sh build_dmg.sh Tests/VerifyAll.sh Tests/VerifyCore.sh \
    Tests/VerifyEngine.sh Tests/VerifyDiskCleanup.sh Tests/VerifyDeveloperCleanup.sh Tests/VerifyLocalization.sh Tests/VerifyDistribution.sh Tests/VerifyDMG.sh
git diff --check
echo 'PASS: all selected complete regression targets'
