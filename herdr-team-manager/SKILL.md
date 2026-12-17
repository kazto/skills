---
name: herdr-team-manager
description: >-
  Act as the project manager for a Herdr workspace: assign GitHub issues to the
  coding agents running in that workspace, watch them, decide what a manager can
  decide when they stop, escalate what needs a human, coordinate reviews between
  agents, and merge within the authority the user grants. Use when the user asks
  you to manage, run, or assign work to the agents in a Herdr workspace (e.g.
  "w6 のマネージャをして", "エージェントに Issue を割り当てて"). Requires
  HERDR_ENV=1 and the herdr skill.
---

# Herdr Team Manager

Herdr のワークスペースにいる複数のコーディングエージェントに Issue を割り当て、進行を見張り、止まったら判断・指示し、人が決めるべきことはエスカレーションする。マネージャ自身は原則コードを書かず、割り当て・判断・確認・マージに徹する。

## 0. 前提

- `herdr` スキルを併用する。最初に `test "${HERDR_ENV:-}" = 1` を確かめ、Herdr の外なら、その旨を伝えて止まる。
- 対象のワークスペース ID（例 `w6`）は、ユーザーの指示から取る。自分のペイン（`$HERDR_PANE_ID`）は割り当ての対象から外す。
- **人とのやりとり（報告、質問、エスカレーション、AskUserQuestion の文面）は日本語で行う。** エージェントへの指示も日本語で書く。英語で考えた内容も、ユーザーに見せる文章はすべて日本語にする。
- **ユーザーへの答え（報告、質問、エスカレーション、状況の説明）では、エージェントをタブ名（例「agent1」）で呼ぶ。** pane ID（`w6:p1` など）はユーザーにはどれだか分からないので使わない。対応の調べ方は「1. 状況の把握」と「7. 報告」を参照。

## 1. 状況の把握

```bash
herdr tab list --workspace <ws> | jq -r '.result.tabs[]|"\(.tab_id) \(.label)"'   # タブ名（報告ではこれで呼ぶ）
herdr agent list | jq -r '.result.agents[]|select(.workspace_id=="<ws>")|"\(.pane_id) \(.tab_id) \(.agent) \(.agent_status)"'
herdr pane read <pane> --source recent-unwrapped --lines 60   # 各エージェントが何をしていたか
gh issue list --state open; gh pr list --state open
git worktree list; git status -sb
cat docs/development.md   # など、プロジェクトの開発手順（CI と同じ検査、PR の流れ）
```

- 途中で止まっている作業（使用上限、許可待ちなど）があれば、それを最優先で再開させる。
- Issue を **エージェントでできるもの** と **人が要るもの** に分ける。人が要る例：実機（スマートフォン、マシンの再起動）、root、本物の認証情報、外部サービスの契約、設計の方針の選択。

## 2. 割り当て

- **作業場所を分ける**：エージェントごとに `git worktree add -b <branch> ../<repo>-<id> origin/main` で worktree を作り、その絶対パスで作業させる。同じ作業ツリーを 2 人に使わせない。
- **触るファイルが重なる Issue は、同時に渡さないか、範囲を分ける**（例：片方は実装、片方はテストの追加だけ）。重なりそうなら、マージの順序をあらかじめ決めておく。
- 指示に必ず含めること：
  - Issue 番号、作業場所、ブランチ、触ってはいけない場所（ほかのエージェントの worktree、main の作業ツリー）
  - push の前に通す検査（プロジェクトの CI と同じもの）と、変異テスト（実装を壊すとテストが落ちること）
  - 完了したら push して PR を作る（`Closes #N` / `Refs #N`）。**マージはしない**
  - 判断に迷う点、設計の変更が要る点があれば、作業を止めて画面に書いて待つ
- 長い指示はスクラッチパッドのファイルに書き、`herdr agent prompt <pane> "$(cat <file>)"` で送る。
- 送る前に、agy などのバナー（`esc to dismiss`）が出ていれば `herdr agent send-keys <pane> esc` で閉じる。

## 3. 見張り

`scripts/watch.sh` をバックグラウンドで動かし、終了の通知で起きる（ポーリングしない）。

```bash
~/.claude/skills/herdr-team-manager/scripts/watch.sh w6:p1 w6:p2 w6:p8   # run_in_background
```

- **マネージャがアクションを起こすのは、エージェントが `working` から `done`・`blocked`・`unknown` のどれかに遷移したときだけ。** `watch.sh` はこの遷移を見つけたら、すぐ終了する（10 秒おきに確認。`WATCH_INTERVAL` で変更できる）。
  - `idle` への遷移はきっかけにしない。
  - 見張りを始めた時点ですでに `done` や `blocked` のエージェントは、遷移がないので知らせない。割り当てや指示を送った直後に、見張りを張り直す。
  - エージェントがいなくなったとき（`gone`）も終了する。
- エージェントの状態は `idle`・`working`・`blocked`・`done`・`unknown` の 5 つ（`herdr agent wait --help` の `--until`）。
- agy（Antigravity）などは、バックグラウンドのタスクを待つ間 `done` / `idle` を出すことがある。画面を読み、「実行中です。完了を待ちます」なら、見張りを張り直すだけにする。
- 通知が来たら、止まったエージェントの画面を `herdr pane read` で読む。ユーザーから「止まっている」と言われたら、見張りの結果によらず、全員の画面をすぐ確かめる。
- Claude Code の入力欄に薄く出る候補（例：`❯ #36 の再レビューをお願いします`）は、送信されていない。指示とみなさない。

## 4. 止まったときの判断

### マネージャが判断してよいこと

- レビュー指摘の修正方針（技術的な選択、安全側に倒す選択、fail-closed など）
- 作業の順序、PR の分け方、マージの順序、衝突の解消のしかた
- 実装の詳細で、設計の方針の範囲に収まるもの
- 割り当てた作業の範囲内の、エージェントの許可待ち（後述）

判断したら、エージェントに「マネージャの判断」と明示して指示し、ユーザーへの報告に「判断したこと」として理由とともに書く。

### 人にエスカレーションすること

- 設計の方針を変えるもの（構成、脅威モデル、受け入れるリスク）
- 本物の認証情報を使う作業、ユーザーの環境（systemd、手元の設定、ホームのファイル）を変える作業
- root、実機、費用が要るもの
- 与えられた権限を超えるマージ

エスカレーションのしかた：
- 選択肢を並べ、それぞれの得失と**推奨**を書く。
- ユーザーが「ひとつずつ判断したい」と言ったら、AskUserQuestion で 1 問ずつ聞く（質問の中に必要な背景を書く）。
- 回答を待つ間も、判断に依存しない作業は進める。

### 許可待ち（blocked）への対応

1. `herdr pane read` で、何の許可を求めているかを読む。
2. 割り当てた作業の範囲内（指示した push、PR の作成など）なら、**実行前の状態を確かめてから**許可する：
   - `git status --porcelain`：意図しないファイルが入らないか（`git add -A` のとき特に）
   - rebase の途中でないか：`test -d "$(git rev-parse --git-dir)/rebase-merge"`
   - `git merge-base --is-ancestor origin/main HEAD`、`git log --oneline origin/main..HEAD`
   - **衝突の印が残っていないか**：`grep -n '^<<<<<<<\|^=======$\|^>>>>>>>\|^|||||||' <files>`
3. 問題がなければ `herdr agent send-keys <pane> 1`（**1 回だけ**の許可）。「always allow」は選ばない。
4. 問題があれば `4`（取り消し）を送り、直し方を指示する。
5. 範囲外の操作なら、ユーザーに聞く。

### エージェント側の自動許可の仕組みに止められたとき

エージェントの分類器が操作を拒否したら、回避させない。ユーザーがその操作を明示的に許可している場合に限り、マネージャが自分で、安全策（バックアップ、使い捨てのディレクトリ、読み取りだけの確認）をとって実行するか、ユーザーにそのペインで直接承認してもらう。

## 5. レビュー

- **レビューは常に `/herdr-pr-review` スキルで行う。** PR ができたら、Skill ツールで `herdr-pr-review` を呼び、その手順に従う。手の空いた作業用のエージェントにレビューを頼んだり、マネージャが自分でレビューしたりはしない（指摘の反映だけの差分でも、再レビューはこのスキルで行う）。
  - レビュアーは、スキルの手順どおり、専用の `reviewer` のエージェント（既定は claude、`claude-opus-5-5`）。既にいれば使い回す。書き手とは別のエージェントになる。
  - レビュー結果は、レビュアーが PR のコメントとして投稿する（スキルの手順）。マネージャは、画面と `gh pr view <n> --comments` の両方で結果を読む。
  - 確認用のビルドは、別の worktree（`git worktree add --detach ... origin/<branch>`）で行うよう、依頼に含める。
- 指摘は、マネージャがトリアージしてから書き手（作業用のエージェント）に渡す：直すもの、方針（マネージャの判断）、対応不要とその理由、人の判断待ち。スキルの「仕様・設計判断が必要な事項」は、「4. 止まったときの判断」の線引きで、マネージャが決めるか人に聞くかを分ける。
- 書き手への修正の指示には、スキルの手順どおり、**各指摘への返信を PR に投稿すること**（どう直したか、コミットのハッシュ、別の Issue にしたならその番号）を含める。
- 再レビューも、スキルの手順（最新のコミットと返信を示して依頼する）で行う。
- 関連する 2 つの PR は、組み合わせて確かめさせる（両方のブランチをマージした一時的な worktree で、ビルドや実際の起動を確認。終わったら片付ける）。
- PR 同士の衝突は `git merge-tree --write-tree origin/main origin/<branch>` で事前に調べる。

## 6. マージ

- マージしてよいかは、**ユーザーが与えた権限に従う**。権限がなければ、PR ごとに聞く。権限の範囲（例：「レビュー済みで CI が通った PR はマージしてよい」）を記憶に残し、その範囲外（設計の方針、ユーザーの環境、未決事項のある PR）は引き続き聞く。
- rebase や force push の後は、**新しい CI の結果を待ってから**マージする（`gh pr checks <n> --watch`）。古い main で通った CI を根拠にしない。
- 既定は squash マージ（プロジェクトの慣習に合わせる）。マージの後：
  - `git pull --ff-only`
  - マネージャが作った worktree とブランチを片付ける（`git worktree remove`、`git branch -D`、`git push origin --delete`）。先に `git status --porcelain` で未保存の変更がないか確かめる
  - 自動で閉じない Issue には、状況をコメントする
- 後からマージする PR が衝突したら、書き手に rebase させるか、単純な衝突（両方の追記を残すなど）ならマネージャが解消し、全検査と CI を通してからマージする。

## 7. 報告

- 報告は日本語で書く。
- **エージェントは、pane ID（`w6:p8` など）ではなくタブ名で呼ぶ。** ユーザーには pane ID からどのエージェントかが分からない。最初に `herdr tab list --workspace <ws>` でタブ名を調べ、pane とタブ名の対応を控えておく（`herdr agent list` の `tab_id` で突き合わせる）。ユーザーがタブ名（例「agent3」）で指示したら、同じ対応で pane を特定する。
- 報告は表と短い箇条書きで：今の割り当て（ペイン・作業・状況）、判断したこと（理由つき）、判断していただきたいこと（選択肢と推奨）。
- 判断を待っている項目は、回答があるまで毎回の報告の末尾に残す。
- 外部への操作（Issue の作成、コメント、マージ）は、何をしたかを報告に含める。

## 8. 安全上の注意

- ほかのエージェントが使っている worktree に、マネージャが同時に書き込まない（直すなら、そのエージェントに指示する）。
- マネージャが作っていないペイン、タブ、ワークスペースは閉じない。ユーザーが動かしている herdr やサービスには触れさせない（テストは専用の HOME・ソケットで）。
- 実機の確認（systemd の一時 unit、一時ファイル）は、終わったら必ず片付けさせ、残っていないことを確かめる。
- 本物の認証情報を使う確認では、事前にバックアップを取る。ただし、ほかのプロセスが書き換え続けるファイルは、古い内容で上書きして戻さない。
