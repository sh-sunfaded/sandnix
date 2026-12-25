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

- ビルド固定コミット: `e50af2d5a40529a7d5f49310fe8bc31c83a48851c2019e0203ef9388a7963bf5`
- Go: `go 1.25.0`
- 公式MCP Go SDK: `v1.9.1`

## 現在の状態

現在の実装は`ping`、デフォルト拒否のallowlist、人間の承認を待つ承認ゲート、stderrへの監査ログ、Oracle Cloudのモックアダプタである。実際のOracle Cloudアクセスは今後の実装対象である。

MCPサーバはワークロードとは別のイメージ`sandnix-mcp-broker`に組み込み、別コンテナで起動する。ワークロード内の`sandnix-mcp`コマンドがstdioの接続口で、supervisorのUnixソケットを経由してMCPサーバにつながる。

| 受け渡し | 内容 |
| --- | --- |
| `SANDNIX_POLICY_FILE` | brokerイメージ内の許可ポリシー。`modules/oracle-access.nix`が宣言から生成する |
| `SANDNIX_TOKEN_FILE` | supervisorがbrokerだけにマウントする短命トークン。`{"token", "scope": "nichika", "expiresAt"}`形式のJSON |
| `SANDNIX_APPROVAL_DIR` | 承認の依頼と判断を受け渡すディレクトリ。brokerは依頼だけを書き込め、判断は読み取り専用。ワークロードにはマウントしない |

## 承認の手順

破壊的操作（現在は`oci_stop_instance`）は、許可リストに載せた上で、呼び出しごとに人間が承認する。supervisorと同じユーザーで、ホストの別の端末から実行する。

```sh
nix run path:.#approve            # 待っている依頼の一覧
nix run path:.#approve -- <id>    # 内容を表示し、approve か deny を入力する
```

- 承認は、表示した内容の1回の実行だけに有効である。
- 拒否、期限切れ（`mcp.approvalTimeoutSeconds`、既定は300秒）、呼び出し側の切断では実行しない。
- 同じMCP接続で同時に待てる依頼は1件である。
- 依頼、判断、判断したユーザー名を監査ログに記録する。
- 依頼が届いたことの通知はない。一覧を確認する必要がある。
- **端末の確認は、人間であることの証明ではない。** ホスト上でsupervisorと同じユーザーとして動くプログラムは承認できてしまう。エージェントをホスト側で直接動かさないこと。

## 検証

sandnix側の`tests/mcp-contract.sh`で、`ping`による接続確認、allowlist外の操作の拒否、未承認の破壊的操作の拒否、通常運用側へのアクセス拒否、トークン非混入を検査する。結果は`docs/verification.md`に記録する。

## 変更管理

MCPサーバの実装を追加または変更した場合は、そのコミットをsandnix側の固定コミットとして同時に更新する。ドキュメントだけの変更はビルド固定コミットを変更しない。
