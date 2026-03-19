# セットアップガイド

Auto-Dev Frameworkを使って、EC2上でClaude Codeに24時間自律開発させるまでの手順。
SSHを切断しても動き続ける状態がゴールです。

---

## 前提条件

| 項目 | 要件 |
|------|------|
| VM | 2vCPU / 4GB RAM（AWS t4g.medium 推奨） |
| OS | Ubuntu 24.04 LTS（systemd必須） |
| Docker | Docker Engine + Docker Compose v2 |
| Claude Code | `claude` コマンドが動作すること |
| Python | 3.12+ |
| GitHub CLI | `gh` コマンド（任意、リポジトリ操作用） |

```bash
# Docker未インストールの場合
curl -fsSL https://get.docker.com | sh

# Claude Code未インストールの場合
npm install -g @anthropic-ai/claude-code

# Claude Code認証
claude auth login
```

---

## Step 1: フレームワークのインストール（共通）

```bash
# フレームワークをクローン
git clone https://github.com/metaliontend-crypto/auto-dev-framework.git /tmp/auto-dev-framework
cd /tmp/auto-dev-framework

# インストール（/opt/auto-dev/ に配置）
sudo ./scripts/install.sh
```

これで以下が完了します:
- `devops` ユーザー作成 + Docker グループ追加
- `/opt/auto-dev/` にフレームワークファイル配置
- systemd サービス登録（`auto-dev.service`）
- cron ジョブ登録（死活監視、ディスク監視、バックアップ等）
- journald / logrotate 設定

## Step 2: シークレット設定（共通）

```bash
# Anthropic APIキー
echo 'YOUR_ANTHROPIC_API_KEY' | sudo tee /opt/auto-dev/.secrets/anthropic-api-key > /dev/null
sudo chmod 600 /opt/auto-dev/.secrets/anthropic-api-key

# Teams Webhook URL（任意、通知不要ならスキップ）
echo 'YOUR_TEAMS_WEBHOOK_URL' | sudo tee /opt/auto-dev/.secrets/teams-webhook-url > /dev/null
sudo chmod 600 /opt/auto-dev/.secrets/teams-webhook-url
```

---

## パターン A: 空のリポジトリから始める

ゼロからシステムを作らせる場合。「患者管理システムをReact+FastAPI+PostgreSQLで作って」のような指示。

### A-1. プロジェクトディレクトリ作成 + 初期化

```bash
# プロジェクトディレクトリを作成
sudo mkdir -p /opt/auto-dev/projects/my-new-app
sudo chown -R devops:devops /opt/auto-dev/projects/

# init-project.sh でフレームワーク初期化
/opt/auto-dev/scripts/init-project.sh /opt/auto-dev/projects/my-new-app
```

出力例:
```
[1/10] Initializing git repository
[2/10] Creating .state directory
[3/10] Copying state templates
[4/10] Creating .specs directory
[5/10] Creating goal template
[6/10] Creating .gitignore
[7/10] Installing pre-commit hooks
[8/10] Deploying CLAUDE.md
[9/10] Deploying Skills (10 skills)
[10/10] Linking project
```

### A-2. ゴールを書く

```bash
cat > /opt/auto-dev/projects/my-new-app/.state/goal-structure.md << 'EOF'
# Goal Structure

## Final Goal
患者管理システムを作る。患者の登録・検索・編集ができるWebアプリ。

## Interpreted Scope
- Includes: [患者CRUD, 検索, ログイン認証, ダッシュボード]
- Excludes: [請求管理, 予約管理, 外部API連携]

## Tech Stack
- Frontend: React + TypeScript
- Backend: FastAPI (Python)
- Database: PostgreSQL
- Other: Docker, Redis (セッション管理)

## Success Criteria
- [ ] 患者を登録できる（名前、生年月日、性別、連絡先）
- [ ] 患者を検索できる（名前、ID）
- [ ] 患者情報を編集・削除できる
- [ ] ログイン認証が動作する
- [ ] 全APIにテストがある
- [ ] Docker Composeで一発起動できる
EOF
```

### A-3. Dockerfileを用意

空のプロジェクトなので、最低限のDockerfileが必要です。
Claude Codeが自動で改善しますが、起動時に必要です。

```bash
cat > /opt/auto-dev/projects/my-new-app/Dockerfile << 'EOF'
FROM python:3.12-slim
WORKDIR /app
RUN pip install fastapi uvicorn pytest ruff httpx sqlalchemy alembic psycopg2-binary
COPY . /app/
EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=5s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')" || exit 1
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
EOF
```

### A-4. docker-compose.ymlのカスタマイズ（任意）

デフォルトのdocker-compose.ymlがコピー済み。必要に応じて編集:

```bash
# config.jsonのDocker設定を確認・編集
vi /opt/auto-dev/projects/my-new-app/.state/config.json
```

主な変更ポイント:
```json
{
  "docker": {
    "app_service": "app",
    "test_command": "pytest",
    "build_command": "pip install -r requirements.txt",
    "lint_command": "ruff check ."
  }
}
```

### A-5. 起動 → SSH切断OK

```bash
# Docker環境を先に起動（初回はイメージビルドが走る）
cd /opt/auto-dev/projects/my-new-app
docker compose up -d --build

# systemdサービスを有効化して起動
sudo systemctl enable auto-dev
sudo systemctl start auto-dev

# 起動確認
sudo systemctl status auto-dev
journalctl -u auto-dev -f  # ログをリアルタイム確認（Ctrl+Cで抜ける）
```

**ここでSSHを切断しても、systemdが自律開発を継続します。**

---

## パターン B: 既存リポジトリに導入する

すでにある程度コードがあるプロジェクトに後からAuto-Devを導入する場合。

### B-1. 既存リポジトリをクローン

```bash
sudo mkdir -p /opt/auto-dev/projects
sudo chown -R devops:devops /opt/auto-dev/projects/

# 既存リポジトリをクローン
cd /opt/auto-dev/projects
git clone https://github.com/your-org/your-existing-app.git
```

### B-2. init-project.sh で初期化（既存コードは壊れない）

```bash
/opt/auto-dev/scripts/init-project.sh /opt/auto-dev/projects/your-existing-app
```

init-project.shは **既存ファイルを上書きしません**:
- `.git/` が既にあればスキップ
- `.state/goal-structure.md` が既にあればスキップ
- `.gitignore` は追記のみ（重複チェック付き）
- `.state/`, `.specs/`, `.claude/commands/`, `CLAUDE.md` を追加

### B-3. ゴールを書く（既存プロジェクト用に調整）

```bash
cat > /opt/auto-dev/projects/your-existing-app/.state/goal-structure.md << 'EOF'
# Goal Structure

## Final Goal
既存の患者管理システムに予約機能を追加する。

## Interpreted Scope
- Includes: [予約CRUD, カレンダー表示, 予約通知, 既存患者との紐付け]
- Excludes: [既存機能の変更, DB移行, 認証変更]

## Tech Stack
- Frontend: React + TypeScript (既存)
- Backend: FastAPI (既存)
- Database: PostgreSQL (既存)
- Other: Docker (既存)

## Success Criteria
- [ ] 患者に対して予約を作成できる
- [ ] カレンダービューで予約一覧が見える
- [ ] 予約の変更・キャンセルができる
- [ ] 既存のテストが壊れない
- [ ] 新機能のテストカバレッジ80%以上
EOF
```

### B-4. config.jsonを既存プロジェクトに合わせる

```bash
vi /opt/auto-dev/projects/your-existing-app/.state/config.json
```

既存プロジェクトのコマンドに合わせて変更:

```json
{
  "docker": {
    "compose_file": "docker-compose.yml",
    "app_service": "web",
    "test_command": "python -m pytest tests/ -v",
    "build_command": "pip install -r requirements.txt",
    "lint_command": "ruff check src/",
    "type_check_command": "mypy src/",
    "coverage_command": "pytest --cov=src --cov-report=term"
  }
}
```

### B-5. Dockerfileが既にある場合

既存のDockerfile/docker-compose.ymlがあるなら、フレームワークのテンプレートは不要。
`config.json` のサービス名を既存に合わせるだけでOK。

既存にDockerfileがない場合はパターンAのA-3を参考に作成。

### B-6. 起動 → SSH切断OK

```bash
cd /opt/auto-dev/projects/your-existing-app
docker compose up -d  # 既存のdocker-compose.ymlで起動

sudo systemctl enable auto-dev
sudo systemctl start auto-dev

# 確認
sudo systemctl status auto-dev
journalctl -u auto-dev -f
```

**ここでSSHを切断しても、systemdが自律開発を継続します。**

---

## 起動後の運用

### ログ確認

```bash
# リアルタイムログ
journalctl -u auto-dev -f

# 直近1時間のログ
journalctl -u auto-dev --since "1 hour ago"

# Claude Codeのセッションログ
journalctl -u auto-dev | grep "\[claude\]"
```

### 進捗確認

```bash
# タスク状態
ls /opt/auto-dev/project/.specs/tasks/backlog/   # 未着手
ls /opt/auto-dev/project/.specs/tasks/in-progress/ # 実行中
ls /opt/auto-dev/project/.specs/tasks/done/       # 完了

# 判断履歴
tail -20 /opt/auto-dev/project/.state/decisions.jsonl | python3 -m json.tool

# セッション情報
cat /opt/auto-dev/project/.state/session.json | python3 -m json.tool

# コンテキスト（今何をしているか）
cat /opt/auto-dev/project/.state/context-snapshot.md
```

### 自律度の手動切替

```bash
# Level 3（フル自律）に切替
echo "3" > /opt/auto-dev/project/.state/autonomy-level

# Level 2（通常）に戻す
echo "2" > /opt/auto-dev/project/.state/autonomy-level
```

### 緊急停止

```bash
# 方法1: 次サイクルで停止（ソフト）
touch /opt/auto-dev/project/.state/KILL_SWITCH

# 方法2: 即時停止
sudo systemctl stop auto-dev

# 方法3: 完全停止（Docker含む）
sudo systemctl stop auto-dev
cd /opt/auto-dev/project && docker compose down

# 再開
rm -f /opt/auto-dev/project/.state/KILL_SWITCH  # KILL_SWITCHがあれば削除
sudo systemctl start auto-dev
```

### Teams通知が来ない場合

```bash
# webhookが設定されているか確認
cat /opt/auto-dev/.secrets/teams-webhook-url

# 手動テスト
curl -s -X POST -H "Content-Type: application/json" \
  -d '{"title":"Test","text":"Auto-Dev test notification","themeColor":"0076D7"}' \
  "$(cat /opt/auto-dev/.secrets/teams-webhook-url)"
```

---

## トラブルシューティング

### サービスが起動しない

```bash
# ログ確認
journalctl -u auto-dev -n 50 --no-pager

# StartLimitBurst超過の場合
sudo systemctl reset-failed auto-dev
sudo systemctl start auto-dev
```

### Claude Code認証切れ

```bash
# devopsユーザーで認証し直す
sudo -u devops claude auth login
sudo systemctl restart auto-dev
```

### ディスクフル

```bash
docker system prune -af
journalctl --vacuum-size=500M
sudo systemctl restart auto-dev
```

### サーキットブレーカーが開いたまま

```bash
# リセット
cat > /opt/auto-dev/project/.state/circuit-breaker.json << 'EOF'
{
  "consecutive_failures": 0,
  "max_consecutive_failures": 5,
  "total_failures_in_hour": 0,
  "max_failures_per_hour": 10,
  "status": "closed",
  "last_failure_at": null,
  "last_reset_at": null
}
EOF
```

---

## チェックリスト

起動前に全て確認:

```
[ ] Docker動作確認      : docker run --rm hello-world
[ ] Claude Code認証     : claude --version
[ ] APIキー設置         : cat /opt/auto-dev/.secrets/anthropic-api-key
[ ] install.sh実行済み  : ls /etc/systemd/system/auto-dev.service
[ ] init-project.sh実行 : ls /opt/auto-dev/project/.state/config.json
[ ] goal-structure.md記入: cat /opt/auto-dev/project/.state/goal-structure.md
[ ] Dockerfile存在      : ls /opt/auto-dev/project/Dockerfile
[ ] Docker起動確認      : cd /opt/auto-dev/project && docker compose ps
[ ] systemd有効化       : sudo systemctl enable auto-dev
[ ] サービス起動        : sudo systemctl start auto-dev
[ ] ログ確認            : journalctl -u auto-dev -f
```

全てチェックしたら、**SSHを切断しても自律開発が継続します。**
