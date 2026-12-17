---
name: herdr-pr-review
description: >-
  Run an iterative PR/Issue review and fix loop using a sibling coding agent
  managed by Herdr (default: Claude Code with claude-opus-5-5). Use when the
  user asks to review a PR or issue via Herdr, apply review findings, request
  re-reviews, and merge when ready. Requires HERDR_ENV=1 and the herdr skill.
---

# Herdr PR Review Loop

Herdr 上の別ペインにレビュー用エージェントを起動し、PR / Issue のレビュー・指摘修正・再レビュー・CI 確認・マージまでを一貫して進める手順。

## 前提条件

- `herdr` スキルを併用する。最初に `test "${HERDR_ENV:-}" = 1` を確認し、Herdr 外であればその旨を伝えて停止する。
- 既定のレビュー担当エージェントは `claude`、モデルは `claude-opus-5-5`（ユーザーから別エージェント・モデルの指定があればそちらを使う）。

## 1. レビュアーの起動（初回のみ）

1. すでに同じレビュー対象用のライブエージェントがいないか確認する：
   ```bash
   herdr agent list
   herdr pane layout --pane "$HERDR_PANE_ID"
   ```
   - 既存の `reviewer` が使える場合は新しく作らず再利用する。
2. 現在のペイン形状（横長なら `right`、縦長なら `down`）に合わせてフォーカスを奪わず分割する：
   ```bash
   herdr pane split --current --direction right --cwd "$PWD" --no-focus
   ```
3. 返ってきた `.result.pane.pane_id` でエージェントを起動する（Claude Code の Opus 5.5 は `--model claude-opus-5-5`）：
   ```bash
   herdr agent start reviewer --kind claude --pane <pane_id> -- --model claude-opus-5-5
   ```
   - モデル名エラーが出た場合は `herdr agent read reviewer --source recent-unwrapped --lines 40` で推奨名を確認し、`herdr agent prompt reviewer "/model <model_id>"` で切り替える。

## 2. レビュー依頼

以下を明示してプロンプトを送る：

- 対象（PR 番号・Issue 番号・ワークツリー／ブランチ・重点観点）
- コードの編集は行わずレビューのみ行うこと
- レビュー結果は PR コメントに記載すること（`gh pr comment <PR番号>` や PR レビューコメント）
- マージ可能であるときは「マージ可」と明記すること

```bash
herdr agent prompt reviewer "<PR番号/Issue番号/ワークツリー・重点観点・コード編集禁止・PRコメントへの記載指示>" --wait --timeout 300000
```

完了後、出力および PR コメントを読み取る：

```bash
herdr agent read reviewer --source recent-unwrapped --lines 300
gh pr view <PR番号> --comments
```

## 3. レビュー結果の報告と修正

- 指摘を以下の 2 種類に整理してユーザーへ報告する：
  1. **明確なバグ・退行・権限漏れ・テスト不足**
  2. **仕様・設計判断が必要な事項**（既存仕様との不整合、別 Issue へ切り出すかどうかの判断など）
- 仕様・設計判断が含まれる場合は、選択肢・推奨案・根拠を示してユーザーの判断を仰いでから修正に着手する。
- 修正後：
  - `check`（lint/format）・`typecheck`・ビルド・実行可能なテストをすべて通す。
  - 変更をコミット・push して PR を更新する。
  - **PR のレビューコメントに返信する形で、各指摘をどう直したか（コミットハッシュ・変更概要・別 Issue へ切り出した場合はその番号）を記載する**：
    - Pull Request Review Comment（コード行へのコメント）の場合：スレッドに直接返信する：
      ```bash
      gh api repos/{owner}/{repo}/pulls/<PR番号>/comments/<comment_id>/replies -f body="..."
      ```
    - 通常の PR コメント（`issuecomment`）の場合：元のコメント URL（`#issuecomment-...`）や項目番号を明示・引用して返信コメントを投稿する：
      ```bash
      gh pr comment <PR番号> --body "..."
      ```

## 4. 再レビューとマージ判定

1. 最新コミットハッシュと対応返信コメントを明示し、前回の指摘が解消されているかと新たな問題がないかの再レビューを依頼する（再レビュー結果も PR コメントに記載してもらう）。
2. 並行して `gh pr checks <PR番号>` で CI の状態を確認する（ローカルで実行できない DB テスト等がある場合、CI の結果を必須の確認根拠にする）。
3. マージ可否を判定する：
   - **ブロッカー・要判断事項・未更新のドキュメント/PR 本文・CI 未通過が残っている場合**：マージせず、残件と対応案（別 Issue への切り出し等）をユーザーに報告して指示を待つ。
   - **ユーザーからマージ許可が出ており、かつブロッカー解消・ドキュメント整合・PR 本文更新・CI 成功がそろった場合**：
     1. 未対応のフォローアップ事項があれば別 Issue を作成し、設計書に参照を追記して push する。
     2. PR 本文を最新の変更・確認状況に更新し、Draft を解除する：
        ```bash
        gh pr edit <PR番号> --body "..."
        gh pr ready <PR番号>
        ```
     3. 最終コミットの CI 完了を待ってからマージする（`gh pr checks <PR番号> --watch` → `gh pr merge <PR番号> --squash --delete-branch`）。
