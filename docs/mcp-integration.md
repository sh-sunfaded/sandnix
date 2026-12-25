# sandnixとsandnix-mcp-serverの接続契約

## 対象

- `sh-sunfaded/sandnix`: Linux OS、コンテナイメージ、隔離、リソース制限、MCPサーバのビルドと起動設定を担当する。
- `sh-sunfaded/sandnix-mcp-server`: GoのMCPサーバ本体、HTTPSゲートウェイ、allowlist、監査ログ、にちか用Oracle Cloudリソースへのアクセスを担当する。

## プロセス配置

目的は、Vibe Workから隔離コンテナの環境を自由に使えるようにすることである。MCPサーバはVibe WorkのカスタムMCPコネクタからだけ使い、ワークロードコンテナからは使えない。

```text
Vibe Work
  └─ HTTPS（Tailscale FunnelがTCPを転送するだけで、TLSは解かない）
       └─ supervisor: 127.0.0.1:8443でTCPを中継するだけで、TLSは解かない
            └─ gateway: TLSを終端し、Bearerトークンを検査する
                 └─ stdio
                      └─ broker: allowlist、短命トークンの検査、監査ログ
                           ├─ にちか用のOracle Cloudリソース（モック）
                           └─ Unixソケット
                                └─ supervisor: docker execでコマンドを渡す
                                     └─ ワークロードコンテナ

ワークロードコンテナ: MCPへの経路、ソケット、MCP用のコマンドを持たない
```

三つのコンテナはすべて非root、read-only、capabilityなし、`--network=none`で動く。gatewayはUnixソケットで待ち受けるので、ネットワークを必要としない。

| コンテナ | マウントするもの |
| --- | --- |
| ワークロード | なし |
| broker | Oracle Cloudの短命トークン、コマンド実行を依頼するソケット |
| gateway | TLS証明書と鍵、接続用トークン、待ち受け用ソケットのディレクトリ |

## 起動

Vibe Workから使う場合は、「公開とVibe Workへの登録」のコマンドで起動から公開まで行える。公開せずに起動する場合は次のとおり。

```sh
secrets=~/.config/sandnix   # リポジトリの外
(umask 077; mkdir -p "$secrets"; openssl rand -hex 32 > "$secrets/gateway-token")
nix run path:.#supervisor-debian -- \
  --tls-cert "$secrets/fullchain.pem" --tls-key "$secrets/privkey.pem" \
  --gateway-token-file "$secrets/gateway-token" \
  -- sleep infinity
```

- 最後のコマンドがワークロードの寿命になる。`sleep infinity`なら、止めるまで動き続ける。
- Oracle Cloud系のツールを使う場合は、`--token-file "$secrets/oracle-token.json"`を加える。

- **鍵とトークンをリポジトリのディレクトリに置かない。** `path:.`はディレクトリ全体を、同じホストの全ユーザーが読めるNixストアへコピーする。
- 証明書、鍵、接続用トークンがそろわなければMCPサーバは起動しない。TLSや認証を無効にする設定はない。
- これらのオプションをすべて省くと、ワークロードだけが動く。
- 待ち受けは`127.0.0.1`だけである。外部からの接続は、「公開とVibe Workへの登録」の方法で中継する。ポートは`--gateway-port`で変更できる。
- MCPサーバはワークロードと同時に終了する。
- 証明書とトークンは起動時に読む。交換するときは再起動する。Oracle Cloudの短命トークンが切れた後は、再起動するまでOracle Cloud系の操作を拒否する。
- ゲートウェイやbrokerが途中で止まると、接続できなくなる。自動では再起動しない。

## ワークロードでのコマンド実行

`workload_exec`は、bashスクリプトをワークロードコンテナの中で実行し、出力と終了コードを返す。

- **できる範囲はワークロードの隔離と同じである。** 非root、read-only rootfs、外部接続なし、CPU・メモリ・プロセス数の上限がそのまま適用される。書き込めるのは`HOME`と`/tmp`（各256MiB）だけである。
- ファイルは呼び出しをまたいで残り、セッションの終了で消える。
- 1回の実行は60秒（`mcp.execTimeoutSeconds`）で止まる。長い処理は`setsid`でバックグラウンドに回し、出力をファイルに書く。同時に実行できるのは8件までである。
- 出力は64KiBで切れる。
- コマンドは標準入力で渡すので、ホストのコマンド行には現れない。brokerはDockerのソケットを持たない。
- 監査ログにはコマンドのSHA-256、長さ、終了コードだけを残す。コマンドに秘密が含まれうるため、本文は記録しない。

宣言の既定では拒否し、`flake.nix`の`supervisor-debian`と`supervisor-rhel`で許可している。

## リソース区分

Oracle Cloudリソースは「にちか用」と「通常運用用」に分ける。MCPサーバにはにちか用のリソースだけへの経路を与え、通常運用側へのアクセスを許可しない。

## 許可ポリシーと承認

承認はVibe Work側で行い、sandnixとMCPサーバの内部にファイルによる承認の仕組みは持たない（廃止済み）。

デフォルトは拒否とし、許可した操作だけをallowlist（`mcp.allowedTools`）で定義する。許可していないツールは、Vibe Workの関数の一覧にも現れない。操作は監査ログに記録する。

破壊的操作の承認は、Vibe Workの関数ごとの許可で行う。

| 関数 | sandnixの既定 | Vibe Workでの設定 |
| --- | --- | --- |
| `ping` | 許可 | Always allowにできる |
| `oci_list_instances` | 許可 | Always allowにできる |
| `workload_exec` | 拒否（`flake.nix`で許可） | 自由に使うならAlways allowにする |
| `oci_stop_instance` | **拒否** | **必ず手動承認。Always allowにしない** |

- **sandnixは、承認の有無を確認できない。** 承認の結果はMCPサーバに届かない。`oci_stop_instance`をallowlistに載せると、接続用トークンを持つ呼び出しはすべて実行される。そのため既定では拒否し、載せる前にVibe Workの設定を確認する。
- Always allowの設定は利用者ごとである。承認画面にもAlways allowの選択肢があるので、選ばないこと。
- 監査ログの`destructive_call`には、破壊的操作の引数を記録する。これは実行の記録で、承認の記録ではない。

## 公開とVibe Workへの登録

ゲートウェイを[Tailscale Funnel](https://tailscale.com/docs/features/tailscale-funnel)（ベータ版）で公開し、Vibe Workから接続用トークンでつなぐ。TLSはゲートウェイまで通る。

1. ホストにTailscaleを入れて`tailscale up`でログインし、管理画面でHTTPS証明書とFunnelを有効にする。root以外で使う場合は、先に`sudo tailscale set --operator=$USER`を実行する。
2. 次のコマンドで、トークンと証明書の用意、sandnixの起動、公開をまとめて行う。Ctrl+Cで、公開とsandnixの両方が止まる。

   ```sh
   nix run path:.#publish-debian   # RHEL系はpublish-rhel
   ```

3. 表示された`https://<マシン名>.<tailnet名>.ts.net/mcp`を、Vibe Workの管理者画面でカスタムMCPコネクタの「Server URL」に登録する（[公式の手順](https://docs.mistral.ai/vibe/work/web/connectors/mcp-connectors)）。認証には、`~/.config/sandnix/gateway-token`の中身をBearerトークンとして使う。
4. `ping`、`workload_exec`の順に試し、Functionsタブで関数ごとの許可を設定する。

注意点は次のとおり。

- **接続用トークンを持つ人は、誰でもワークロードでコマンドを実行できる。** 漏れた疑いがあれば公開を止め、`gateway-token`を削除してから起動し直し、Vibe Workにも新しいトークンを登録する。
- `oci_stop_instance`を許可したまま公開しない。トークンを持つ相手には、Vibe Workの手動承認が効かない。
- ホスト名は公開の証明書の記録（Certificate Transparency）に載るため、秘密にはならない。
- 証明書は起動時に更新する。長く動かし続ける場合は、期限（90日）が切れる前に起動し直す。

## 認証情報

- どの認証情報も、イメージ、リポジトリ、ログに含めない。
- 接続用トークンはMCPクライアントとgatewayだけが持つ。32文字以上の乱数を使う。
- Oracle Cloudの短命トークンはbrokerだけが持つ。gatewayとワークロードには渡さない。

| 受け渡し | 内容 |
| --- | --- |
| `SANDNIX_POLICY_FILE` | イメージ内の許可ポリシー。`modules/oracle-access.nix`が宣言から生成する |
| `SANDNIX_TOKEN_FILE` | brokerだけにマウントする短命トークン。`{"token", "scope": "nichika", "expiresAt"}`形式のJSON |
| `SANDNIX_TLS_CERT_FILE`、`SANDNIX_TLS_KEY_FILE` | gatewayだけにマウントする証明書と鍵（PEM） |
| `SANDNIX_GATEWAY_TOKEN_FILE` | gatewayだけにマウントする接続用トークン |
| `SANDNIX_WORKLOAD_SOCKET` | brokerがコマンドの実行を依頼するUnixソケット |
| `SANDNIX_GATEWAY_SOCKET` | gatewayが待ち受けるUnixソケット |

## 固定バージョン

- MCPサーバのビルド固定コミット: `7053c50b90edfdba332f395fd8e241e91018802c3ad69f70b5b6818228564eeb`
- Go: `go 1.25.0`
- 公式MCP Go SDK: `v1.9.1`

## 検証

sandnix側の`tests/mcp-contract.sh`で、TLSと認証、allowlist外の操作の拒否、通常運用側へのアクセス拒否、ワークロードからMCPに到達できないこと、秘密情報の非混入を検査する。結果は`docs/verification.md`に記録する。

## 変更管理

MCPサーバの実装を追加または変更した場合は、そのコミットをsandnix側の固定コミットとして同時に更新する。ドキュメントだけの変更はビルド固定コミットを変更しない。
