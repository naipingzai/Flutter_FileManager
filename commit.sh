#!/usr/bin/env bash
# 单提交推送策略：始终在 main 上，将当前工作区全部内容压缩为一笔根提交并推送，
# 触发 GitHub Actions（push -> main）。
# 用法：./commit.sh ["提交说明"]
set -euo pipefail
cd "$(dirname "$0")"

MSG="${1:-feat: FlutterFileManager}"
BRANCH="main"
REMOTE="${REMOTE:-origin}"

# 防止误提交到其他本地分支：功能改动始终落在 main。
if [ "$(git branch --show-current)" != "$BRANCH" ]; then
  git checkout -q "$BRANCH" 2>/dev/null || git checkout -q -b "$BRANCH"
fi

git add -A

# 无论当前历史有多少笔提交，都用当前工作区生成一笔新的根提交。
tree="$(git write-tree)"
commit="$(git commit-tree "$tree" -m "$MSG")"
git reset --hard "$commit" >/dev/null

git push --force-with-lease "$REMOTE" "$BRANCH" 2>&1 | tail -2

echo "提交：$(git log --oneline -1)"
echo "仓库提交数：$(git rev-list --count HEAD)"
