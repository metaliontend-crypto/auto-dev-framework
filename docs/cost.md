# Cost Optimization Strategy

## API Model Pricing (Reference)

| Model | Input (1M tokens) | Output (1M tokens) |
|-------|-------------------|---------------------|
| Opus | $15 | $75 |
| Sonnet | $3 | $15 |
| Haiku | $0.80 | $4 |

Claude Code Max (subscription) の場合はAPI従量課金ではなく月額固定。
レートリミットがあるため、24/365自律運転では到達する可能性あり。

## Model Selection Rules (LLM判断不要)

| タスクカテゴリ | モデル | 理由 |
|---------------|--------|------|
| アーキテクチャ設計 | opus | 複雑な依存関係の理解 |
| セキュリティ監査 | opus | 見落としリスク最小化 |
| 複数ファイル横断リファクタ | opus | 広いコンテキスト統合 |
| 2回連続失敗のリトライ | opus | sonnetで解けなかった問題 |
| 機能実装 (中規模) | sonnet | コスト対品質のバランス最良 |
| バグ修正 | sonnet | 十分な推論力 |
| テスト作成 | sonnet | パターン的だが正確さ必要 |
| ドリフトチェック | sonnet | 意味的比較が必要 |
| リント修正・フォーマット | haiku | 機械的変換 |
| ドキュメント生成 | haiku | 定型的 |
| 依存関係更新 | haiku | 機械的作業 |
| IDLEチェック | haiku | 状態確認のみ |
| コンテキスト保存 | haiku | 要約作業 |

判断はSkill内のルールテーブルで静的に行う。LLM呼び出しで「どのモデルを使うか」を判断させない。

## Dynamic Loop Interval

| 状態 | タスクキュー | 間隔 | 理由 |
|------|------------|------|------|
| ACTIVE | 3件以上 | 15m | 十分な作業時間確保 |
| NORMAL | 1-2件 | 10m | 標準 |
| LOW | 0件 (自動生成中) | 20m | 急ぐ必要なし |
| IDLE | 自動生成も完了 | 30-60m | 監視モード |
| SLEEP | IDLE 3回連続 | 停止 | 外部トリガー待ち |

## Auto Task Generation Cost Control

最大のコストリスク: タスク枯渇後の自動生成ループ。

### 品質ゲート (無限ループ防止)

各フェーズに定量的な完了基準を設ける:

| Phase | 完了基準 | 超えたら |
|-------|---------|---------|
| リファクタリング | 循環的複雑度 <= 閾値 | Phase 2へ |
| テスト強化 | カバレッジ >= 目標値 | Phase 3へ |
| パフォーマンス最適化 | ベンチマーク >= 目標値 | Phase 4へ |
| セキュリティ監査 | bandit/semgrep 検出ゼロ | Phase 5へ |
| 改善提案 | Teams通知 -> 人間承認待ち | IDLE移行 |

**Phase 5で必ず人間ゲートが入る。Level 3でも改善提案の自動実装はしない。**

### コスト試算

#### Scenario A: 活発な開発期 (1日20タスク + 自動5タスク)

```
Opus  (10%):  2.5タスク x (150K in x $15/1M + 40K out x $75/1M) = $12.19/日
Sonnet(60%): 15.0タスク x (100K in x $3/1M  + 30K out x $15/1M) = $11.25/日
Haiku (30%):  7.5タスク x (80K in x $0.8/1M + 20K out x $4/1M)  = $1.08/日
コンテキストオーバーヘッド (セッション分割で10%に抑制):            = $2.45/日
VM (t4g.medium equivalent):                                      = $0.80/日
----------------------------------------------------------------------
合計: ~$28/日, ~$840/月
```

#### Scenario B: 安定運用期 (1日5タスク + 自動10タスク)

```
合計: ~$19/日, ~$570/月
```

#### Scenario C: 最適化後 (品質ゲート + セッション分割 + 動的間隔)

```
合計: ~$12/日, ~$360/月
```

#### IDLE期

```
Haikuチェック + VM のみ: ~$1-2/日, ~$30-50/月
```

## Session Lifecycle Cost Optimization

長寿命セッションではターンごとにコンテキスト全体が再送信される:

```
Turn 1:   5K tokens input   = $0.015 (Sonnet)
Turn 50:  200K tokens input = $0.60
Turn 100: 500K tokens input = $1.50  <- 1ターンあたり
```

### 対策

1. **ワーカー分離**: 実装は `claude --print` で別セッション。/loopのコンテキストを汚染しない
2. **予防的リセット**: 20サイクルでセッション新規作成。状態はファイルから復元
3. **IDLEでの停止**: タスクもないのにコンテキストを積み上げない
4. **高速再起動ループ防止**: `MIN_SESSION_DURATION_SEC=60` により、セッションが60秒未満で終了した場合はソフト障害として扱い、即座の再起動ループによるAPI費用の浪費を防止

## VM Cost Optimization

| Provider | Instance | Spec | Monthly |
|----------|----------|------|---------|
| AWS | t4g.medium | 2vCPU, 4GB, ARM | ~$24 |
| Azure | B2pts v2 | 2vCPU, 4GB, ARM | ~$25 |
| GCP | t2a-standard-2 | 2vCPU, 4GB, ARM | ~$24 |

ARM (Graviton/Ampere) が同スペックで20%安価。Claude Code (Node.js) はARM互換。

### Spot/Preemptible Instance

| Provider | 名称 | 割引率 |
|----------|------|--------|
| AWS | Spot Instance | 最大90% |
| Azure | Spot VM | 最大90% |
| GCP | Preemptible/Spot VM | 最大91% |

中断リスクあり。状態をファイルに永続化していれば復旧可能。
月額 $3-8 に削減できる。

## Cost Monitoring

`.state/metrics.jsonl` にタスクごとのトークン消費量を記録:

```jsonl
{"ts":"2026-03-19T10:00:00Z","task":"TASK-042","model":"sonnet","input_tokens":95000,"output_tokens":28000,"duration_sec":180,"status":"success"}
```

日次レポート (Teams通知) に含める:
- 当日のAPI推定コスト
- モデル別使用比率
- 自動生成タスク vs 人間投入タスクの比率
