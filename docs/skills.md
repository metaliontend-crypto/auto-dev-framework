# Skills Specification

## Skills一覧

| Skill | 責務 | 使用モデル |
|-------|------|-----------|
| goal-guardian | ゴール管理 + ドリフト検出 | sonnet |
| task-decomposer | ふわっとした指示 -> タスク分解 | opus |
| task-prioritizer | 優先順位・依存関係・次タスク選択 | sonnet |
| model-selector | ルールベースでopus/sonnet/haiku選択 | (LLM不要) |
| docker-dev | Docker内でコード生成・テスト実行 | タスク依存 |
| quality-gate | テスト通過・リント・カバレッジ判定 | sonnet |
| context-keeper | 状態スナップショット・復元 | haiku |
| teams-notifier | 進捗・判断・エラー通知 | (LLM不要) |

## goal-guardian

ゴール管理とドリフト検出を統合したSkill。

### 責務

1. `.state/goal-structure.md` の生成・管理
2. 実装がゴールから逸脱していないかチェック（ドリフト検出）
3. スコープの暴走防止

### ゴール構造化

ユーザーのふわっとした指示を受けて、以下の構造に変換する:

```markdown
## 最終ゴール
[ユーザーの原文]

## 解釈されたスコープ
- 含む: [...]
- 含まない: [...]

## 技術スタック
- Frontend: [...]
- Backend: [...]
- Database: [...]

## 成功基準
- [ ] 検証可能な基準1
- [ ] 検証可能な基準2
```

### ドリフト検出 (3層)

**Layer 1: 構造ドリフト (機械的)**
- architecture.md に定義されたディレクトリ構造 vs 実際のファイル構成

**Layer 2: 依存ドリフト (機械的)**
- 想定外のパッケージ追加の検出

**Layer 3: 意味的ドリフト (LLM判定, sonnet)**
- 直近5タスクのdiff要約 vs goal-structure.md の比較
- スコープ外の機能実装、技術スタック逸脱、過剰最適化の検出

### 出力

```json
{
  "drift_detected": false,
  "severity": "none",
  "description": "",
  "recommended_action": ""
}
```

severity が "high" の場合、タスク実行を一時停止してTeams通知。

## task-decomposer

ゴールからタスクへの分解を担当。

### 責務

1. goal-structure.md を読み、実装タスクに分解
2. 各タスクに完了条件（テストコマンド or 検証コマンド）を必須付与
3. 生成したタスク群を自己検証（もう一度レビュー）

### タスクmd仕様

```markdown
# TASK-{id}: {タイトル}

## 概要
{何をするか}

## 完了条件
- [ ] {テストコマンド or 検証可能な基準}

## 依存タスク
- TASK-{id} (なければ "なし")

## 推定複雑度
simple | medium | complex

## 技術メモ
{実装のヒント、参考ファイル等}
```

### 粒度ルール

- 1タスク = 1ファイルまたは1機能
- 推定変更行数: 50~200行
- 3回連続失敗 → タスク分解が間違いと判定 → 再分解

## task-prioritizer

タスクの実行順序を決定。

### 優先順位ルール

1. 依存関係の解決（トポロジカルソート）
2. ブロッカータスク優先（他タスクの依存元）
3. 推定複雑度: simple → medium → complex の順（成功体験を積む）
4. 失敗タスクのリトライは3サイクル後に再投入

### 出力

次に実行すべきタスクIDを `.state/current.json` に書き出す。

## model-selector

ルールベースでモデルを選択。LLM呼び出しは行わない。

### 選択ルール

```
opus:
  - タスク複雑度 = complex
  - カテゴリ: architecture, security-audit, multi-file-refactor
  - 2回連続失敗した sonnet タスクのリトライ

sonnet:
  - タスク複雑度 = medium
  - カテゴリ: feature, bugfix, test, drift-check
  - デフォルト

haiku:
  - タスク複雑度 = simple
  - カテゴリ: lint-fix, docs, dependency-update, format, idle-check
  - コンテキスト保存 (context-keeper)
```

### 判断フロー

```
1. タスクmdの「推定複雑度」を読む
2. カテゴリキーワードでマッチ
3. リトライ回数でアップグレード判定
4. モデル名を返す
```

## docker-dev

Docker内でのコード生成・テスト実行を担当。

### 責務

1. docker-compose環境の起動・停止管理
2. `docker compose exec` 経由でのコマンド実行
3. テスト結果の収集

### 実行フロー

```
1. docker compose up -d (未起動時)
2. docker compose exec app {build command}
3. docker compose exec app {test command}
4. テスト結果を .state/results/{task-id}.json に書き出し
5. タスク失敗時: docker compose down (環境リセット)
```

### 設定

`config.json` の `docker` セクションで対象サービス名を指定する。フィールド名は `app_service`（デフォルト: `"app"`）。

### ヘルスチェック

docker-compose内の全サービスがhealthyであることを確認してから実行開始。

## quality-gate

タスク完了の品質判定。

### チェック項目

| チェック | ツール | 必須/推奨 |
|---------|-------|----------|
| テスト通過 | pytest / jest / etc | 必須 |
| リント | eslint / ruff / etc | 必須 |
| 型チェック | tsc / mypy / etc | 推奨 |
| カバレッジ | coverage / istanbul | 推奨 |
| セキュリティ | bandit / semgrep | 推奨 |

### 判定結果

```json
{
  "passed": true,
  "checks": {
    "tests": { "status": "pass", "detail": "42 passed, 0 failed" },
    "lint": { "status": "pass", "detail": "0 errors" },
    "coverage": { "status": "warn", "detail": "72% (target: 80%)" }
  }
}
```

- 必須チェックが1つでもfail → タスク失敗
- 推奨チェックのwarn → ログに記録、タスクは成功扱い

### サーキットブレーカー連携

quality-gateの判定結果は `circuit-breaker.json` に反映される。

- 失敗時: `consecutive_failures` と `total_failures_in_hour` をインクリメント
- 成功時: 両カウンタをリセット
- `total_failures_in_hour` は最後の失敗から60分経過で自動リセット
- サーキットブレーカーが `open` 状態の場合、一定時間後に `half-open` に遷移し、1タスクだけプローブ実行を許可。プローブ成功で `closed` に復帰

## context-keeper

コンテキスト圧縮への対策。

### 責務

1. 各/loopサイクル終了時に `.state/context-snapshot.md` を更新
2. 重要な判断を `.state/decisions.jsonl` に追記
3. セッションリセット時の復元プロンプト生成

### context-snapshot.md の内容

```markdown
## 最終更新: {timestamp}

## 現在のフェーズ
{planning | implementing | reviewing | idle}

## 直近の作業
- TASK-042: ユーザー認証API実装 (完了)
- TASK-043: ログイン画面実装 (実行中)

## 重要な判断
- ORMにPrismaを選択（型安全性重視）
- 管理画面はv1スコープ外

## 既知の問題
- PostgreSQL接続プール上限に注意 (max 20)

## 次にやるべきこと
- TASK-043の続行 (ログインフォームのバリデーション)
```

### decisions.jsonl のフォーマット

```jsonl
{"ts":"2026-03-19T10:00:00Z","type":"tech_choice","decision":"ORMにPrismaを選択","reason":"型安全性","alternatives":["TypeORM","Drizzle"]}
{"ts":"2026-03-19T10:30:00Z","type":"scope","decision":"管理画面はv1スコープ外","reason":"ゴール達成に不要"}
```

## teams-notifier

Teams Webhook経由の通知。通知スロットリング機能を内蔵。

### 通知種別

| 種別 | 条件 | 最小間隔 |
|------|------|---------|
| INFO | タスク完了 | 1時間 |
| WARNING | リトライ、軽微エラー | 10分 |
| CRITICAL | サーキットブレーカー、認証切れ | 2分 |
| REPORT | 5タスク完了ごとの進捗報告 | - |
| DAILY | 日次サマリー (cron) | - |

### スロットリング

同一キーの通知を短時間に繰り返さない。ただし抑制が5回連続したらエスカレーション送信。

### 通知フォーマット

```json
{
  "title": "[INFO] TASK-042 完了",
  "text": "ユーザー認証API実装。テスト全通過 (12 passed)。",
  "themeColor": "0076D7"
}
```
