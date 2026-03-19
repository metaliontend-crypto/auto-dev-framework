# Auto-Dev Framework

EC2上でClaude Codeを自律運転し、Docker内で安全にシステム開発を行うフレームワーク。

ふわっとした指示から最終ゴールまで、24/365で完全自動開発を実現する。

## Quick Start

```bash
# 1. リポジトリをクローン
git clone <this-repo> /opt/auto-dev
cd /opt/auto-dev

# 2. インストール (任意のLinux VM: AWS, Azure, GCP, on-premise)
sudo ./scripts/install.sh

# 3. シークレット設定
echo 'sk-ant-...' > /opt/auto-dev/.secrets/anthropic-api-key
echo 'https://...' > /opt/auto-dev/.secrets/teams-webhook-url
chmod 600 /opt/auto-dev/.secrets/*

# 4. プロジェクト初期化
./scripts/init-project.sh /path/to/your/project

# 5. ゴール設定 (ふわっとした指示でOK)
vim /path/to/your/project/.state/goal-structure.md

# 6. 起動
sudo systemctl enable auto-dev
sudo systemctl start auto-dev
```

## Cloud Support

AWS, Azure, GCP, any Linux VM with systemd + Docker で動作。
クラウド固有サービスへの依存なし。

| Cloud | Recommended VM | Spot Price |
|-------|---------------|------------|
| AWS | t4g.medium (ARM) | ~$8/month |
| Azure | B2pts v2 (ARM) | ~$8/month |
| GCP | t2a-standard-2 (ARM) | ~$8/month |

## Architecture

詳細は [docs/architecture.md](docs/architecture.md) を参照。

```
systemd → immortal.py (薄い殻: 起動・復旧のみ)
  └── Claude Code (長寿命オーケストレーター)
        ├── /loop 動的間隔 (10m~60m)
        │   └── claude --print でワーカー起動 → Docker内で実装・テスト
        ├── Skills (goal-guardian, task-decomposer, quality-gate 等)
        ├── .state/ (ファイルベース状態管理)
        └── Docker環境 (internal network, 外部露出ゼロ)
```

## Design Principles

1. **Claude Code + Skills が主役** — SDKは「落ちたら再起動する」だけの薄い殻
2. **Docker内で完結** — 開発対象は全てコンテナ内。ホストへの影響ゼロ
3. **ファイルが真のステート** — セッションは揮発性。git + .state/ が永続層
4. **止まらない** — 判断に迷ったら安全な方を選んで進む。タスクが尽きたら自分で作る
5. **暴走しない** — サーキットブレーカー、品質ゲート、キルスイッチで多段防御

## Documentation

- [docs/architecture.md](docs/architecture.md) — 全体設計
- [docs/skills.md](docs/skills.md) — Skills仕様
- [docs/operations.md](docs/operations.md) — 運用ガイド（systemd, cron, 監視）
- [docs/security.md](docs/security.md) — セキュリティ設計
- [docs/cost.md](docs/cost.md) — コスト最適化戦略

## License

MIT
