# Security Design

## Threat Model

AIが自律的にコードを書き、実行し、コミットするシステムの脅威:

| 脅威 | リスク | 対策レイヤー |
|------|--------|-------------|
| AI生成コードの脆弱性 (SQLi, XSS等) | 高 | pre-commitフック |
| 依存関係汚染 (typosquatting等) | 高 | パッケージホワイトリスト |
| シークレット漏洩 (APIキー等) | 高 | gitleaks + 環境変数分離 |
| Docker脱出 | 中 | internal network + リソース制限 |
| 暴走 (無限ループ、大量コミット) | 中 | サーキットブレーカー + コミット制限 |
| ホストファイルシステムへの影響 | 中 | systemd ProtectSystem=strict |

## Docker Isolation

### Network

```yaml
networks:
  internal:
    driver: bridge
    internal: true  # 外部アクセス完全遮断
```

- `ports:` は一切使わない。`expose:` のみ
- Docker daemon設定: `"ip": "127.0.0.1"`

### Resource Limits

```yaml
services:
  app:
    deploy:
      resources:
        limits:
          memory: 2G
          cpus: "2.0"
          pids: 256        # fork bomb防止
```

### Filesystem

```yaml
services:
  db:
    read_only: true
    tmpfs:
      - /tmp
      - /run/postgresql
```

## Secret Management

### 保管場所

```
/opt/auto-dev/.secrets/           # git管理外
  anthropic-api-key
  teams-webhook-url
  db-password
```

- `chmod 600` + 実行ユーザーのみ読み取り可能
- `.gitignore` に `.secrets/` を追加
- Claude Codeには直接渡さない。immortal.py が環境変数として注入

### クラウド別のシークレット管理 (任意)

| Provider | Service |
|----------|---------|
| AWS | SSM Parameter Store / Secrets Manager |
| Azure | Key Vault |
| GCP | Secret Manager |

ローカルファイル管理でも十分だが、複数インスタンスで共有する場合はクラウドサービス推奨。

### コミット時の漏洩防止

```bash
# pre-commitフック
gitleaks protect --staged
git secrets --pre_commit_hook
```

検出パターン:
- AWS Key: `AKIA[0-9A-Z]{16}`
- Azure: `AccountKey=[a-zA-Z0-9+/=]{88}`
- GCP: `AIza[0-9A-Za-z-_]{35}`
- Teams Webhook: `https://.*\.webhook\.office\.com/.*`
- Anthropic API Key: `sk-ant-.*`

## AI Generated Code Security

### pre-commit hooks

```yaml
# .pre-commit-config.yaml
repos:
  - repo: https://github.com/PyCQA/bandit
    hooks:
      - id: bandit        # Python脆弱性検出

  - repo: https://github.com/semgrep/semgrep
    hooks:
      - id: semgrep       # 汎用パターンマッチ

  - repo: https://github.com/gitleaks/gitleaks
    hooks:
      - id: gitleaks      # シークレット検出
```

### コミットサイズ制限

1コミットあたり:
- 変更ファイル数: 20以下
- 変更行数: 500行以下
- 超過時: コミット拒否、タスク分割を促す

### 依存関係管理

新規パッケージのインストールは `.specs/allowed-packages.json` で管理:

```json
{
  "python": ["flask", "sqlalchemy", "pytest", "pydantic", "alembic"],
  "node": ["express", "pg", "jest", "typescript", "react"]
}
```

ホワイトリスト外のインストールはブロック + Teams通知。

## Git Safety

### ブランチ保護

- mainへの直接push禁止（Git hosting側で設定）
- AIが操作可能: `feature/ai-*` パターンのみ
- force push完全禁止

### コミット識別

```bash
git config --local user.name "auto-dev-ai"
git config --local user.email "auto-dev@your-domain.com"
```

## Kill Switch Hierarchy

```
L1: .state/KILL_SWITCH ファイル作成     -> 次サイクルで停止 (秒~分)
L2: サーキットブレーカー自動発動        -> 即時停止 (秒)
L3: systemctl stop auto-dev            -> SSH経由で即時
L4: VMインスタンス停止                  -> クラウドコンソール/CLI (分)
```

## VM Security

### Firewall / Security Group

```
Inbound:  SSH (22) from specific IP only
Outbound: HTTPS (443) only (API通信用)
```

### OS Hardening

- 非rootユーザーでサービス実行
- `NoNewPrivileges=true` (権限昇格防止)
- `PrivateTmp=true` (tmp隔離)
- 自動セキュリティ更新 (unattended-upgrades / yum-cron)

### 通知セキュリティ

- **webhook URLの秘匿**: `urllib.request` を使用してTeams通知を送信。curlサブプロセスを使わないため、webhook URLがプロセス一覧 (`ps aux`) に露出しない
- **例外情報の非公開**: 障害時のTeams通知には汎用的なメッセージのみ送信。例外の詳細（スタックトレース等）はTeamsに送信されず、ローカルログにのみ記録
- **共有通知ライブラリ**: `scripts/lib/notify.sh` でシェルスクリプト間の通知処理を共通化。JSON文字列のエスケープ処理を内蔵し、インジェクション防止
