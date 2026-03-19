# Architecture

## Overview

```
EC2 (t4g.medium, Graviton ARM)
|
+-- systemd (auto-dev.service)
|   +-- WatchdogSec=120
|   +-- MemoryMax=4G
|   +-- Restart=always (StartLimitBurst=5/5min)
|   +-- OOMPolicy=stop
|
+-- cron
|   +-- */5  死活監視
|   +-- */15 ディスク監視
|   +-- 0 3  Docker清掃
|   +-- 0 9  日次レポート(Teams)
|   +-- 08:55 祝日・自律度チェック(holiday-check.sh)
|   +-- 日3時 週次メンテナンス(OS更新)
|
+-- immortal.py (薄い殻 -- 責務は3つだけ)
|   +-- Claude Codeプロセスの起動・監視
|   +-- 障害パターン別の復旧 (disk/network/OOM/auth)
|   +-- systemd watchdog通知
|
+-- Claude Code (長寿命オーケストレーター)
      |
      +-- CLAUDE.md (全Skill指示を統合)
      |
      +-- /loop 動的間隔 (10m~60m)
      |   +-- 1. 状態ファイル読み込み
      |   +-- 2. goal-guardian (ドリフトチェック)
      |   +-- 3. task-prioritizer (次タスク選択)
      |   +-- 4. model-selector (モデル決定)
      |   +-- 5. claude --print でワーカー起動
      |   |      +-- Docker内で実装・テスト
      |   +-- 6. quality-gate (結果判定)
      |   +-- 7. 成功->コミット / 失敗->リトライ
      |   +-- 8. teams-notifier (進捗報告)
      |   +-- 9. context-keeper (状態スナップショット保存)
      |
      +-- 20サイクルで自発的セッションリセット
      |   +-- .state/ から状態復元して新セッション開始
      |
      +-- .state/ (真のステート)
      +-- .specs/tasks/ (タスク管理)
      +-- Docker環境 (internal network)
```

## Component Layers

### Layer 1: systemd (プロセス復旧)

immortal.pyの死活のみ管理。責務は最小限。

- `Restart=always` + `StartLimitBurst=5/300s` で無限再起動ループ防止
- `MIN_SESSION_DURATION_SEC` (デフォルト60秒) による高速再起動ループ防止
- `WatchdogSec=120` で immortal.py のハング検知
- `MemoryMax=4G` + `OOMPolicy=stop` でOOM暴走防止
- `ProtectSystem=strict` でホストファイルシステム保護

### Layer 2: immortal.py (薄い殻)

Claude Codeプロセスを起動し、死んだら再起動する。それ以外の責務を持たない。

- `threading.Event` による割り込み可能なスリープ（graceful shutdown対応）
- `urllib.request` によるTeams通知（curlサブプロセスを使わず、webhook URLがプロセス一覧に露出しない）

```python
class ImmortalRunner:
    """責務: 起動・監視・復旧。判断はしない。"""

    def run_forever(self):
        while self.running:
            try:
                self.health_check()         # disk/network/docker
                self.notify_watchdog()      # systemd watchdog
                self.run_claude_session()   # Claude Code起動、終了まで待機
            except RecoverableError as e:
                self.backoff(e)             # exponential backoff
            except FatalError as e:
                self.notify_teams(e, CRITICAL)
                self.shutdown()
```

障害パターン別の対応:

| 障害 | 検知 | 対応 |
|------|------|------|
| OOM Kill | systemd OOMPolicy | 自動再起動 |
| Disk Full | shutil.disk_usage() | Docker prune → 再試行 |
| Network断 | socket connect | exponential backoff (max 5min) |
| API Rate Limit | HTTP 429 | Retry-Afterに従う |
| 認証期限切れ | HTTP 401/403 | CRITICAL通知 → 停止 |
| Claude Codeハング | watchdog timeout | kill → 再起動 |
| Docker daemon停止 | docker ping | systemctl restart docker |

### Layer 3: Claude Code + Skills (頭脳)

全ての開発判断・実行を担う。詳細は [skills.md](skills.md) を参照。

### Layer 4: Docker (隔離環境)

開発対象はすべてDocker内で動作。

```yaml
networks:
  internal:
    internal: true  # 外部アクセス完全遮断

services:
  app:
    expose: ["8000"]       # ports: は使わない
    networks: [internal]
    logging:
      driver: json-file
      options: { max-size: "50m", max-file: "3" }
    deploy:
      resources:
        limits: { memory: 2G, cpus: "2.0" }
```

## State Management

### 設計原則

- **ファイルが真のステート** — Claude Codeのコンテキストは揮発性
- **アトミック書き込み** — 一時ファイル + mv でPOSIXアトミック性を保証
- **flock排他** — 同時書き込み防止
- **gitは永続層** — コミット済み = 安全

### ディレクトリ構造

```
.state/
  goal-structure.md     最終ゴール（構造化済み）
  autonomy-level        "2" or "3"
  config.json           動作設定（loop間隔、閾値等）
  manifest.json         全タスク状態の単一ソース
  current.json          実行中タスク情報
  context-snapshot.md   コンテキスト要約（圧縮対策）
  decisions.jsonl       判断履歴 (append only)
  metrics.jsonl         コスト・性能メトリクス (append only)
  circuit-breaker.json  連続失敗カウンタ
  KILL_SWITCH           存在したら即停止

.specs/
  tasks/
    backlog/            未着手タスク (.md)
    in-progress/        実行中 (常に0~1件)
    done/               完了済み
```

### セッション再起動時の復元プロトコル

Claude Codeのセッションが再起動した場合、以下の順序で状態を復元する:

1. `.state/goal-structure.md` を読み、最終ゴールを把握
2. `.state/manifest.json` を読み、全体進捗を把握
3. `.state/decisions.jsonl` を読み、過去の重要判断を把握
4. `.state/current.json` を読み、中断タスクがあれば復帰判断
5. `.state/context-snapshot.md` を読み、直近の文脈を復元
6. Teams通知で「セッション再開」を報告
7. 作業を継続

## Session Lifecycle

### /loop オーケストレーターの寿命管理

```
セッション開始
  |
  +-- /loop サイクル 1~20
  |     +-- タスク実行 (claude --print でワーカー分離)
  |     +-- 状態更新 (.state/)
  |     +-- コンテキスト保存 (context-keeper)
  |
  +-- サイクル 20到達
  |     +-- context-snapshot.md に最終状態を書き出し
  |     +-- セッション終了を .state/session.json に記録
  |     +-- (immortal.py が新セッションを起動)
  |
  +-- 新セッション開始
        +-- 復元プロトコル実行
        +-- /loop 再開
```

### ワーカーセッション

/loop内から `claude --print` で起動される短命セッション。
1タスク=1ワーカーセッション。オーケストレーターのコンテキストを汚染しない。

```bash
# /loop内からの呼び出し
claude --print --model sonnet \
  "以下のタスクを実装せよ。Docker内で実行・テストすること。
   結果を .state/results/{task-id}.json に書き出せ。
   $(cat .specs/tasks/in-progress/task-042.md)"
```

## Autonomy Levels

| Level | 名称 | 判断ルール | 用途 |
|-------|------|-----------|------|
| 0 | 停止 | 全停止 | メンテナンス時 |
| 2 | 通常 | 自律運転。設計判断はTeams通知+続行 | 平日 |
| 3 | フル自律 | 何があっても止まらない。安全な方を選択+ログ | 土日祝 |

### Level別の判断マトリクス

| 判断場面 | Level 2 | Level 3 |
|---------|---------|---------|
| タスク優先度 | 自分で決める | 自分で決める |
| 設計A or B | Teams通知+続行 | 保守的な方+ログ |
| テスト失敗 | 3回リトライ→skip | 3回リトライ→skip→次へ |
| ゴール解釈の曖昧さ | Teams通知+一時停止 | 解釈ログ+進む |
| 全タスク完了 | Teams通知 | 自動タスク生成→続行 |

### 切替方法

```bash
# ファイル直接変更
echo "3" > .state/autonomy-level

# cron自動切替 (holiday-check.sh に統合)
# 毎日08:55に実行。祝日・週末はLevel 3、平日はLevel 2に自動切替
55 8 * * *  devops /opt/auto-dev/scripts/holiday-check.sh
```

## Auto Task Generation (品質ゲート付き)

タスクが枯渇した場合、以下のフェーズを順に実行する。
各フェーズには定量的な完了基準があり、基準到達で次フェーズへ移行する。

```
Phase 1: リファクタリング
  完了基準: 循環的複雑度 <= 閾値

Phase 2: テスト強化
  完了基準: カバレッジ >= 目標値 (例: 80%)

Phase 3: パフォーマンス最適化
  完了基準: ベンチマーク >= 目標値

Phase 4: セキュリティ監査
  完了基準: bandit/semgrep 検出ゼロ

Phase 5: 改善提案
  → Teams通知して人間の承認待ちキューへ
  → 勝手に実装しない

全Phase完了 → IDLE移行 (loop間隔30~60分に延長)
```

**無限ループ防止**: Phase 5で必ず人間のゲートが入る。Level 3でも改善提案の自動実装はしない。

## Circuit Breaker

```json
{
  "consecutive_failures": 0,
  "max_consecutive_failures": 5,
  "total_failures_in_hour": 0,
  "max_failures_per_hour": 10,
  "status": "closed"
}
```

| 条件 | 動作 |
|------|------|
| 連続失敗5回 | タスク実行停止、Teams CRITICAL通知、ステータスを `open` に遷移 |
| 1時間内失敗10回 | 全停止、Teams通知 |
| テスト全滅 | git revert + 停止 |
| KILL_SWITCH存在 | 即時graceful shutdown |
| open状態で一定時間経過 | `half-open` に遷移、1タスクだけプローブ実行を許可 |
| half-openプローブ成功 | `closed` に復帰、`consecutive_failures` と `total_failures_in_hour` をリセット |
| half-openプローブ失敗 | 再び `open` に遷移 |

`total_failures_in_hour` は最後の失敗から60分経過すると自動的に0にリセットされる。
