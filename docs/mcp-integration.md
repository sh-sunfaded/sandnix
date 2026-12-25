# sandnixとsandnix-mcp-serverの接続契約

## 対象

- `sh-sunfaded/sandnix`: Linux OS、コンテナイメージ、隔離、リソース制限、MCPサーバのビルドと起動設定を担当する。
- `sh-sunfaded/sandnix-mcp-server`: GoのMCPサーバ本体、HTTPSゲートウェイ、allowlist、監査ログ、にちか用Oracle Cloudリソースへのアクセスを担当する。

## プロセス配置

MCPサーバは、Vibe WorkのカスタムMCPコネクタからだけ使う。ワークロードコンテナからは使えない。

```text
Vibe Work
  └─ HTTPS（ここから127.0.0.1までの経路はsandnixの範囲外）
       └─ supervisor: 127.0.0.1:8443でTCPを中継するだけで、TLSは解かない
            └─ gateway: TLSを終端し、Bearerトークンを検査する
                 └─ stdio
                      └─ broker: allowlist、短命トークンの検査、監査ログ
                           └─ にちか用のOracle Cloudリソース（モック）

ワークロードコンテナ: MCPへの経路、ソケット、コマンドを持たない
```

三つのコンテナはすべて非root、read-only、capabilityなし、`--network=none`で動く。gatewayはUnixソケットで待ち受けるので、ネットワークを必要としない。

| コンテナ | マウントするもの |
| --- | --- |
| ワークロード | なし |
| broker | Oracle Cloudの短命トークン |
| gateway | TLS証明書と鍵、接続用トークン、待ち受け用ソケットのディレクトリ |

## 起動

```sh
secrets=~/.config/sandnix   # リポジトリの外
(umask 077; mkdir -p "$secrets"; openssl rand -hex 32 > "$secrets/gateway-token")
nix run path:.#supervisor-debian -- \
  --tls-cert "$secrets/fullchain.pem" --tls-key "$secrets/privkey.pem" \
  --gateway-token-file "$secrets/gateway-token" \
  --token-file "$secrets/oracle-token.json"
```

- **鍵とトークンをリポジトリのディレクトリに置かない。** `path:.`はディレクトリ全体を、同じホストの全ユーザーが読めるNixストアへコピーする。
- 証明書、鍵、接続用トークンがそろわなければMCPサーバは起動しない。TLSや認証を無効にする設定はない。
- これらのオプションをすべて省くと、ワークロードだけが動く。
- 待ち受けは`127.0.0.1`だけである。ポートは`--gateway-port`で変更できる。
- MCPサーバはワークロードと同時に終了する。
- 証明書とトークンは起動時に読む。交換するときは再起動する。Oracle Cloudの短命トークンが切れた後は、再起動するまでOracle Cloud系の操作を拒否する。
- ゲートウェイやbrokerが途中で止まると、接続できなくなる。自動では再起動しない。

## リソース区分

Oracle Cloudリソースは「にちか用」と「通常運用用」に分ける。MCPサーバにはにちか用のリソースだけへの経路を与え、通常運用側へのアクセスを許可しない。

## 許可ポリシーと承認

デフォルトは拒否とし、許可した操作だけをallowlist（`mcp.allowedTools`）で定義する。許可していないツールは、Vibe Workの関数の一覧にも現れない。操作は監査ログに記録する。

破壊的操作の承認は、Vibe Workの関数ごとの許可で行う。

| 関数 | sandnixの既定 | Vibe Workでの設定 |
| --- | --- | --- |
| `ping` | 許可 | Always allowにできる |
| `oci_list_instances` | 許可 | Always allowにできる |
| `oci_stop_instance` | **拒否** | **必ず手動承認。Always allowにしない** |

- **sandnixは、承認の有無を確認できない。** 承認の結果はMCPサーバに届かない。`oci_stop_instance`をallowlistに載せると、接続用トークンを持つ呼び出しはすべて実行される。そのため既定では拒否し、載せる前にVibe Workの設定を確認する。
- Always allowの設定は利用者ごとである。承認画面にもAlways allowの選択肢があるので、選ばないこと。
- 監査ログの`destructive_call`には、破壊的操作の引数を記録する。これは実行の記録で、承認の記録ではない。

## Vibe Workへの登録

登録には管理者の権限が必要である。[公式の手順](https://docs.mistral.ai/vibe/work/web/connectors/mcp-connectors)に従い、サーバURLに`https://<ホスト名>/mcp`、認証にHTTP Bearer Tokenを指定する。

Vibe Workは、有効なTLS証明書を持つHTTPSのURLに到達できることを求める。sandnixは`127.0.0.1`でしか待ち受けないため、**このままではVibe Workから接続できない。** 経路の用意は、外部公開をしない方針との兼ね合いを人間が判断する。経路を用意する場合も、TLSはゲートウェイまで通す。

## 認証情報

- どの認証情報も、イメージ、リポジトリ、ログに含めない。
- 接続用トークンはVibe Workとgatewayだけが持つ。32文字以上の乱数を使う。
- Oracle Cloudの短命トークンはbrokerだけが持つ。gatewayとワークロードには渡さない。

| 受け渡し | 内容 |
| --- | --- |
| `SANDNIX_POLICY_FILE` | イメージ内の許可ポリシー。`modules/oracle-access.nix`が宣言から生成する |
| `SANDNIX_TOKEN_FILE` | brokerだけにマウントする短命トークン。`{"token", "scope": "nichika", "expiresAt"}`形式のJSON |
| `SANDNIX_TLS_CERT_FILE`、`SANDNIX_TLS_KEY_FILE` | gatewayだけにマウントする証明書と鍵（PEM） |
| `SANDNIX_GATEWAY_TOKEN_FILE` | gatewayだけにマウントする接続用トークン |
| `SANDNIX_GATEWAY_SOCKET` | gatewayが待ち受けるUnixソケット |

## 固定バージョン

- ビルド固定コミット: `da2d78f6099d0c79c459c785bb1aa1a5c40ba0f4d8c7bf91b849c98eed75c7d6`
- Go: `go 1.25.0`
- 公式MCP Go SDK: `v1.9.1`

## 検証

sandnix側の`tests/mcp-contract.sh`で、TLSと認証、allowlist外の操作の拒否、通常運用側へのアクセス拒否、ワークロードからMCPに到達できないこと、秘密情報の非混入を検査する。結果は`docs/verification.md`に記録する。

## 変更管理

MCPサーバの実装を追加または変更した場合は、そのコミットをsandnix側の固定コミットとして同時に更新する。ドキュメントだけの変更はビルド固定コミットを変更しない。
