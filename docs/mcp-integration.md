# sandnixとsandnix-mcp-serverの接続契約

## 対象

- `sh-sunfaded/sandnix`: Linux OS、コンテナイメージ、隔離、リソース制限、MCPサーバのビルドと起動設定を担当する。
- `sh-sunfaded/sandnix-mcp-server`: GoのMCPサーバ本体、stdio接続、allowlist、承認ゲート、監査ログ、にちか用Oracle Cloudリソースへのアクセスを担当する。

## プロセス配置

sandnixのsupervisorは、MCPサーバをにちかのワークロードコンテナの外で起動する。にちかとMCPサーバはstdioで接続し、supervisorがその接続を仲介する。にちかのコンテナにはOracle Cloudの認証情報を渡さない。

## リソース区分

Oracle Cloudリソースは「にちか用」と「通常運用用」に分ける。MCPサーバにはにちか用のリソースだけへの経路を与え、通常運用側へのアクセスを許可しない。

## 許可ポリシー

デフォルトは拒否とし、許可した操作だけをallowlistで定義する。削除、停止、権限変更などの破壊的操作は人間の承認を必須にする。操作は監査ログに記録する。

## 認証情報

認証情報はイメージに含めず、起動時に短命・スコープ限定トークンをMCPサーバだけに注入する。トークンをにちかのコンテナ、イメージ、ログに残さない。

## 固定バージョン

- ビルド固定コミット: `fe0734ef4b5d58f9570d8b67a85ebdfaf69ed9b3fcde44ec40030b50b532e9f1`
- Go: `go 1.25.0`
- 公式MCP Go SDK: `v1.9.1`

## 現在の状態

現在の実装は`ping`、デフォルト拒否のallowlist、承認ゲートの骨格、stderrへの監査ログ、Oracle Cloudのモックアダプタである。人間の承認経路は未実装のため、破壊的操作は常に拒否される。実際のOracle Cloudアクセスは今後の実装対象である。

MCPサーバはワークロードとは別のイメージ`sandnix-mcp-broker`に組み込み、別コンテナで起動する。ワークロード内の`sandnix-mcp`コマンドがstdioの接続口で、supervisorのUnixソケットを経由してMCPサーバにつながる。

| 受け渡し | 内容 |
| --- | --- |
| `SANDNIX_POLICY_FILE` | brokerイメージ内の許可ポリシー。`modules/oracle-access.nix`が宣言から生成する |
| `SANDNIX_TOKEN_FILE` | supervisorがbrokerだけにマウントする短命トークン。`{"token", "scope": "nichika", "expiresAt"}`形式のJSON |

## 検証

sandnix側の`tests/mcp-contract.sh`で、`ping`による接続確認、allowlist外の操作の拒否、未承認の破壊的操作の拒否、通常運用側へのアクセス拒否、トークン非混入を検査する。結果は`docs/verification.md`に記録する。

## 変更管理

MCPサーバの実装を追加または変更した場合は、そのコミットをsandnix側の固定コミットとして同時に更新する。ドキュメントだけの変更はビルド固定コミットを変更しない。
