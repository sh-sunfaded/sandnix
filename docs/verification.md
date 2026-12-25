# 検証記録

ステージ1〜3の最小プロトタイプの検証結果です。ステージ4の最終検証ではありません。

## 環境

実施日は2026-12-25（UTC）。

| | 開発環境 | CI（x86_64） | CI（ARM64） |
| --- | --- | --- | --- |
| ランナー | クラウドの開発コンテナ | `ubuntu-24.04` | `ubuntu-24.04-arm` |
| カーネル | 6.18 | 7.0.0 | 7.0.0 |
| cgroup | v1 | v2 | v2 |
| Docker | 29.10.2 | 28.0.4 | 28.0.4 |
| 実行ユーザー | root | 非root | 非root |
| Nix | 2.35.4 | 2.36.1 | 2.36.1 |

- nixpkgs: `nixos-26.05`（`flake.lock`で固定）
- MCPサーバ: `modules/mcp.nix`の`rev`のコミット、Go 1.25系、SDK v1.9.1

## 実行方法

```sh
nix flake show path:.
tests/smoke.sh          # BASES="debian" で片方だけ検査できる
tests/mcp-contract.sh
tests/reproduce.sh
nix run path:.#supervisor-debian -- --token-file token.json
```

- **`path:`を付ける。** このリポジトリはGitのSHA-256形式で、Nix 2.35.4はこの形式を開けない。`nix flake show`だけでは`unknown object format 'sha256'`で失敗する。
- **MCPサーバのソースは事前にNixストアへ追加する。** ビルドは自動でダウンロードしない。検査スクリプトは隣の`../sandnix-mcp-server`（または`MCP_SERVER_DIR`）から固定コミットを自動で追加する。手動の手順はビルドの失敗時に表示される。

GitHub Actions（`.github/workflows/ci.yml`）は、プルリクエストと`main`へのpushのたびに、x86_64とARM64のランナーで同じ検査を実行する。整形、スクリプト、ワークフロー、全システムの評価は`tests/lint.sh`で検査する。

## 結果

CIの初回実行（[sandnix#4](https://github.com/sh-sunfaded/sandnix/pull/4)、コミット`fdab95e`、[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51801011244)）では、エミュレーションなしのx86_64とARM64の両方で、115項目がすべて成功した。

| 検査 | 項目数 | x86_64 | ARM64 |
| --- | --- | --- | --- |
| `tests/smoke.sh`（両系統） | 40 | 成功 | 成功 |
| `tests/mcp-contract.sh`（Debian系） | 34 | 成功 | 成功 |
| `tests/mcp-contract.sh`（RHEL系） | 34 | 成功 | 成功 |
| `tests/reproduce.sh`（両系統） | 7 | 成功 | 成功 |
| ジョブ全体の時間 | | 2分16秒 | 2分13秒 |

`tests/lint.sh`はx86_64だけで実行し、成功した。

検査した内容は次のとおり。全項目が、CIの両アーキテクチャと開発環境で成功した。

| 項目 | Debian系（Debian 13） | RHEL系（AlmaLinux 10） |
| --- | --- | --- |
| イメージのビルドと起動 | 成功 | 成功 |
| 非root（uid 65532）、capabilityなし、`no_new_privs`、seccomp | 成功 | 成功 |
| read-only rootfs（`/tmp`と`HOME`だけ書き込み可） | 成功 | 成功 |
| CPU 2、メモリ4GiB、プロセス512の上限がcgroupに設定される | 成功 | 成功 |
| 外部接続の遮断（ループバックのみ） | 成功 | 成功 |
| stdioでの`ping` | 成功 | 成功 |
| allowlist外と未知のツールの拒否 | 成功 | 成功 |
| 通常運用側コンパートメントの拒否（モック） | 成功 | 成功 |
| 人間が承認した破壊的操作だけの実行（モック） | 成功 | 成功 |
| 拒否、期限切れ、端末なしの承認では実行しない | 成功 | 成功 |
| ワークロードから承認の依頼と判断が見えない | 成功 | 成功 |
| 承認画面で制御文字や双方向文字がエスケープされる | 成功 | 成功 |
| 期限切れ、過長な期限、スコープ違いのトークンの拒否 | 成功 | 成功 |
| トークンがワークロード、監査ログ、コンテナ設定に現れない | 成功 | 成功 |
| supervisor停止時のコンテナの後始末 | 成功 | 成功 |
| 同じ宣言からの再ビルドがビット単位で一致 | 成功 | 成功 |
| メモリ上限の変更が、その値だけに反映される | 成功 | 成功 |

- ARM64のイメージ内で`uname -m`が`aarch64`を返すことを確認した。
- `nix flake show`と`nix eval`は、`path:`付きで両アーキテクチャとも成功した。
- 不正な宣言9種はすべて評価時に拒否された。
- read-only rootfsを外す、ネットワークを開ける、トークンをワークロードにマウントする、の3種の改変を加えると、検査は失敗した。
- 呼び出し側の切断、依頼と判断の不一致、別の依頼への判断で実行しないことは、MCPサーバの単体テストで確認した。
- MCPサーバの単体テストは、Go 1.25.0で成功した。

| 測定値 | Debian系 | RHEL系 | broker |
| --- | --- | --- | --- |
| イメージ（圧縮） | 47MB | 47MB | 3.7MB |
| イメージ（Dockerの表示） | 236MB | 229MB | 26.9MB |

表の値はx86_64のもの。supervisorの起動から終了まで（x86_64、Debian系、`true`を実行、1回測定、イメージ読み込み済み）は0.41秒だった。

### x86_64ホストでARM64を検査する方法

ARM64の検証はCIの実機ランナーで行う。手元にARM64ホストがない場合は、x86_64ホストにQEMU 8.2.2（`qemu-user-static`）を`binfmt_misc`の`F`フラグ付きで登録し、次のように実行できる。

```sh
export NIX_CONFIG="extra-platforms = aarch64-linux"
SYSTEM=aarch64-linux tests/smoke.sh
SYSTEM=aarch64-linux tests/mcp-contract.sh   # BASES=rhel でも実行
SYSTEM=aarch64-linux tests/reproduce.sh
```

この方法で分かるのは、ARM64のバイナリとイメージが動くことだけである。カーネルはx86_64のままなので、隔離と制限はCIの結果で判断する。

## 未検証

- **Oracle CloudのARM64インスタンス。** 6GBメモリでの動作と性能。CIのARM64ランナーは別のクラウドの仮想マシンで、この条件を再現しない。
- RHEL本体とUBI。AlmaLinuxで代用した。
- Podman、rootless Docker、SELinuxが有効なホスト。
- リソース上限に達したときの挙動。

## 未実装

- 実際のOracle Cloudアクセスと、リソース区分の実体（コンパートメント名は仮の値）
- 承認依頼の通知と、承認者の本人確認（現在はホストのユーザー名の記録だけ）
- 短命トークンの発行と更新。supervisorは渡されたファイルを検査して注入するだけである。
- 監査ログの改ざん防止とローテーション
- 外部接続の部分的な許可。宣言できる値は`none`だけである。
- 作業ディレクトリの永続化。`HOME`はコンテナ終了時に消える。
- 言語処理系、AI CLI、GPU offload

## 既知の制約

- 指定のGo 1.25系はサポートが終了している。nixpkgsでは`nixos-26.05`が1.25系を含む最後のリリースのため、これに固定した。イメージのビルドには修正版の1.25.14を使う。`go.mod`は指定どおり`go 1.25.0`である。
- supervisorはDockerを操作できるユーザーで動く。その権限はホストのrootに相当する。
- uid 65532は`/etc/passwd`に登録されていないため、`whoami`は失敗する。
