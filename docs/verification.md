# 検証記録

ステージ1〜3のプロトタイプと、[ステージ4のうち開発環境で実行できた検証](#ステージ4の検証)の結果です。実際のOracle Cloudでの検証は含みません。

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
- MCPサーバ: `modules/mcp.nix`の`rev`のコミット`7053c50b90edfdba332f395fd8e241e91018802c3ad69f70b5b6818228564eeb`、Go 1.25系、SDK v1.9.1

## 実行方法

```sh
nix flake show path:.
tests/smoke.sh          # BASES="debian" で片方だけ検査できる
tests/mcp-contract.sh
tests/reproduce.sh
tests/tools.sh          # 言語処理系とAI CLI
tests/measure.sh        # サイズ、起動時間、メモリの測定（合否は判定しない）
nix run path:.#supervisor-debian   # MCPサーバの起動方法は docs/mcp-integration.md
```

- **`path:`を付ける。** このリポジトリはGitのSHA-256形式で、Nix 2.35.4はこの形式を開けない。`nix flake show`だけでは`unknown object format 'sha256'`で失敗する。
- **MCPサーバの固定コミットは、先にGitHubへpushする。** ビルドは`modules/mcp.nix`の`rev`をGitHubから取得する。`rev`を変えるときは`hash`も更新する。

GitHub Actions（`.github/workflows/ci.yml`）は、プルリクエストと`main`へのpushのたびに、x86_64とARM64のランナーで同じ検査を実行する。整形、スクリプト、ワークフロー、全システムの評価は`tests/lint.sh`で検査する。

## 結果

`workload_exec`を加えた版（[sandnix#9](https://github.com/sh-sunfaded/sandnix/pull/9)、コミット`19502eb`、MCPサーバ`12eb4c2`）は、開発環境とCIの両アーキテクチャで全項目が成功した（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51811830871)）。その後の`main`（`733abc05`）のCIも、両アーキテクチャで全項目が成功した（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51813226881)）。CIのARM64ランナーは実機で、エミュレーションは使っていない。

| 検査 | 項目数 | 開発環境（x86_64） | CI（x86_64） | CI（ARM64） |
| --- | --- | --- | --- | --- |
| `tests/smoke.sh`（両系統） | 42 | 成功 | 成功 | 成功 |
| `tests/mcp-contract.sh`（Debian系） | 63 | 成功 | 成功 | 成功 |
| `tests/mcp-contract.sh`（RHEL系） | 63 | 成功 | 成功 | 成功 |
| `tests/reproduce.sh`（両系統） | 7 | 成功 | 成功 | 成功 |
| ジョブ全体の時間 | | | 2分16秒 | 1分59秒 |

- `tests/lint.sh`の4項目は、開発環境とCIのx86_64で成功した。
- MCPサーバの`go vet ./...`と`go test -race ./...`は、開発環境のGo 1.25.0で成功した。
- CIでは、MCPサーバの固定コミットをGitHubから取得してビルドした。

その後、MCPサーバを`7053c50`（v0.5.1、[sandnix-mcp-server#6](https://github.com/sh-sunfaded/sandnix-mcp-server/pull/6)）に更新した。同時に入った外部公開の仕組み（[sandnix#11](https://github.com/sh-sunfaded/sandnix/pull/11)）は不採用とし、取り消した。取り消した後の構成（[sandnix#13](https://github.com/sh-sunfaded/sandnix/pull/13)、コミット`3929a87`）は、次のとおり確認した（2026-12-25）。

- 上の表の全検査が、開発環境とCIの両アーキテクチャで、同じ項目数（各175項目）で成功した（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51819478558)）。`tests/lint.sh`は開発環境とCIのx86_64で成功した。
- MCPサーバ`7053c50`の`gofmt`、`go vet ./...`、`go test -race ./...`が、開発環境で成功した。
- 開発環境で起動したゲートウェイは、`Accept`なしの`initialize`と認証済みのGETに200を返し、トークンがないGETと誤ったトークンのGETには401を返した。`oci_stop_instance`は拒否した。

続けて、停止処理の途中で次の停止信号が届いても後片付けを終えるように直した（[sandnix#15](https://github.com/sh-sunfaded/sandnix/pull/15)、コミット`0d84ef1`）。`tests/mcp-contract.sh`は2項目増えて各系統65項目、CIの合計は各179項目になった。

- 開発環境と、プルリクエストのCIの両アーキテクチャでは、全項目が成功した（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51822639517)）。
- **マージ後の`main`（`4a2024c`）のCIは、ARM64とlintが成功し、x86_64が失敗した**（179項目中3項目、[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51822977773)）。コードはプルリクエストと同じで、タイミングによって失敗する。

| 失敗した検査 | 原因 |
| --- | --- |
| `workload_exec`の時間制限（Debian系の2項目） | ゲートウェイは、ワークロードのコンテナより先に使えるようになる。その間に`workload_exec`を呼ぶと`invalid container name or ID`で失敗する。開発環境で、起動直後に呼ぶと18回中14回再現した |
| 停止後にコンテナが残らない（RHEL系の1項目） | 停止の直後にコンテナが1つ見えた。秘密のコピーは残っていない。Dockerによる削除の完了を待たずに終了したためと推定する。開発環境の50回では再現せず、未確定 |

この2件は、次のように直した。

- `workload_exec`は、ワークロードのコンテナが動き出すまで最大10秒待つ。ゲートウェイが使えるようになる時点は変わらない。
- 停止処理は、セッションのコンテナがなくなるまで最大10秒、確認と削除を繰り返す。残った場合は、そのIDを表示する。

`tests/mcp-contract.sh`に、コンテナの起動と削除をわざと遅らせる検査を2項目加えた（各系統67項目、合計183項目）。この2項目は修正前のコードで失敗し、修正後に成功した。修正後は、開発環境（x86_64）で全項目が成功し、起動直後の`workload_exec`も12回すべて成功した。停止後にコンテナが見えた原因は推定のままだが、削除が遅れてもコンテナが残らないことを確認した。

この修正（[sandnix#16](https://github.com/sh-sunfaded/sandnix/pull/16)、コミット`694399e`）は、プルリクエストのCI（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51836442640)）と、マージ後の`main`（`c04caf6`）のCI（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51836794195)）の両方で、x86_64とARM64の各183項目とlintがすべて成功した。

### ステージ4の検証

言語処理系とAI CLI（`modules/runtimes.nix`、`modules/ai-cli.nix`）を加え、停止処理を直した版を、開発環境とCIで検査した（2026-12-26、[sandnix#18](https://github.com/sh-sunfaded/sandnix/pull/18)、コミット`100120e`）。プルリクエストのCI（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51938404909)）と、マージ後の`main`（`071b132`）のCI（[実行記録](https://github.com/sh-sunfaded/sandnix/actions/runs/51939021377)）は、どちらも全項目が成功した。

| 検査 | 項目数 | 開発環境（x86_64） | 開発環境（ARM64、QEMU） | CI（x86_64） | CI（ARM64実機） |
| --- | --- | --- | --- | --- | --- |
| `tests/smoke.sh`（両系統） | 42 | 成功 | 成功 | 成功 | 成功 |
| `tests/mcp-contract.sh`（両系統） | 136 | 成功 | 成功 | 成功 | 成功 |
| `tests/tools.sh`（両系統） | 20 | 成功 | 成功 | 成功 | 成功 |
| `tests/reproduce.sh`（両系統） | 7 | 成功 | 成功 | 成功 | 成功 |
| `tests/lint.sh` | 4 | 成功 | 対象外 | 成功 | 対象外 |

JVMとAI CLIの起動、隔離、制限は、CIのARM64実機でも確認した。サイズ、起動時間、メモリはARM64では測定していない。

**言語処理系とAI CLI。** 既定のイメージにはどれも入らない。宣言すると、Java、Scala、Python、Node.jsで小さなプログラムが動き、Codex CLIとGemini CLIの`--version`が成功する。Javaのヒープの上限は、コンテナのメモリ上限（4GiB）から決まる。非rootと外部接続の遮断は変わらず、起動した人の環境変数にあるAPIキーはワークロードに届かない。AI CLIからモデルへの接続は、外部接続がないため確認していない。

**停止後にコンテナが残る原因。** Dockerを遅くして（CPUを50%に制限）再現した。

| 条件 | 修正前（`0d84ef1`） | #16以降 |
| --- | --- | --- |
| ゲートウェイが使えるようになった直後に停止 | 10回中8回、ワークロードが動いたまま残った | 10回中0回 |
| 3つのコンテナがそろってから停止 | 10回中0回 | 10回中0回 |

- 原因は、Dockerがコンテナを作っている途中に停止処理が一覧を取り、そのコンテナを見落とすことである。
- #16の後も、起動がさらに遅れると見落とす隙間が残っていた。負荷をかけた検査で1回失敗して分かった。停止処理が、起動を待つDockerのクライアントを先に止めていたためである。クライアントを止めず、コンテナの削除に合わせて終わらせるように直した。
- 遅れた起動を再現する検査を`tests/mcp-contract.sh`に加えた（各系統68項目）。修正前のコードで失敗し、修正後は、6本を同時に動かしても全項目が成功した。
- `main`のCIで見えた1件（上の表のRHEL系）は、コンテナがそろってからの停止で、この条件では再現しなかった。**その1件の原因は推定のままである。**

**`kill -9`の後。** 使い捨ての秘密で確かめた。秘密のコピーだけでなく、**3つのコンテナとゲートウェイの待ち受けも動き続け、認証も引き続き必要だった**（トークンなしは401）。[既知の制約](#既知の制約)の手順で、すべて片付いた。

**秘密の非混入と監査ログ。** `tests/mcp-contract.sh`が両系統で確認した。Oracle Cloudへのアクセスはモックで、開発環境に実際の認証情報はない。

### Vibe Code CLIからの接続

開発環境（x86_64）で、同じホストのVibe Code CLI 3.2.9から`https://127.0.0.1:8443/mcp`に接続した（2026-12-25）。証明書はSANが`IP:127.0.0.1`の使い捨ての自己署名で、`SSL_CERT_FILE`で渡した。**モデルは、決まったツール呼び出しだけを返す代役を使った。** CLI、TLS、認証、MCPの通信は本物である。

| 操作 | HTTPステータス | 結果 |
| --- | --- | --- |
| `initialize` | 200 | 成功。TLS 1.3で、証明書とホスト名の検証は有効 |
| `tools/list`（`/mcp sandnix`） | 200 | `ping`、`workload_exec`、`oci_list_instances`の3件 |
| `ping` | 200 | `{"pong":"pong"}` |
| `workload_exec`（`echo local-cli-ok`） | 200 | 出力`local-cli-ok`、終了コード0 |
| 誤ったトークン | 401 | CLIが認証の拒否を表示 |
| 証明書を渡さない | なし | TLSの検証で拒否 |

- `ping`と`workload_exec`は、CLIの承認画面で許可してから実行された。
- トークンと秘密鍵は、CLIの設定とログ、監査ログ、コンテナのログと設定、プロセスの引数のどれにも現れなかった。
- `TERM`で止めた後、コンテナ、セッションのディレクトリ、秘密のコピーは残らなかった。

### 実際のモデルからの利用

上と同じ構成で、CLIのモデルを実際のものに替えて確認した（`main`の`c04caf6`、2026-12-25）。接続用トークンがモデルに渡らないように、CLIの`bash`ツールは無効にした。

| モデル | 結果 |
| --- | --- |
| Mistral Large 4（CLIの標準） | **未確認。** ゲートウェイの`initialize`と`tools/list`は成功したが、モデルの呼び出しは契約の利用枠の上限で拒否された（402）。ツールの呼び出しには至っていない |
| Gemini（`gemini-3.5-flash-lite`、OpenAI互換API） | 検証用の中継を挟んで成功。モデルが選んだ`ping`は`{"pong":"pong"}`、`workload_exec`（`printf sandnix-ok`）は出力`sandnix-ok`、終了コード0を返した。HTTPステータスはどちらも200 |

- **GeminiはCLIに直接つなぐと使えない。** 互換APIのストリーミング応答にはツール呼び出しの`index`がなく、CLIが`Tool call chunk missing index`で止まる。検証では、`127.0.0.1`だけで待ち受けてこの番号を補う中継を使った。中継はリポジトリに含めていない。
- どちらのツールも、CLIの承認画面で1回ずつ許可した。監査ログには許可と結果が残り、コマンド本文は残らなかった。SHA-256は実行したコマンドと一致した。
- 接続用トークン、短命トークン（モック）、TLSの鍵は、使用したイメージ、ログ、コンテナの設定、ワークロード、CLIの保存ファイル、モデルへの送信内容のどれにも現れなかった。
- `TERM`で止めた後、コンテナ、プロセス、待ち受け、秘密のコピーは残らなかった。

検査した内容は次のとおり。

| 項目 | Debian系（Debian 13） | RHEL系（AlmaLinux 10） |
| --- | --- | --- |
| イメージのビルドと起動 | 成功 | 成功 |
| 非root（uid 65532）、capabilityなし、`no_new_privs`、seccomp | 成功 | 成功 |
| read-only rootfs（`/tmp`と`HOME`だけ書き込み可） | 成功 | 成功 |
| CPU 2、メモリ4GiB、プロセス512の上限がcgroupに設定される | 成功 | 成功 |
| 外部接続の遮断（ループバックのみ） | 成功 | 成功 |
| HTTPS経由の`ping` | 成功 | 成功 |
| トークンなし、誤ったトークン、別サイトのページ、平文HTTP、TLS 1.1の拒否 | 成功 | 成功 |
| ゲートウェイの待ち受けが`127.0.0.1`だけ | 成功 | 成功 |
| 証明書か接続用トークンが欠けると起動しない | 成功 | 成功 |
| allowlist外と未知のツールの拒否 | 成功 | 成功 |
| 通常運用側コンパートメントの拒否（モック） | 成功 | 成功 |
| `oci_stop_instance`は既定で拒否。宣言した場合だけ実行（モック） | 成功 | 成功 |
| `workload_exec`がワークロードの中で動き、隔離と上限を保つ | 成功 | 成功 |
| `workload_exec`の時間制限、出力の上限、既定での拒否、監査ログ | 成功 | 成功 |
| ツールの種別（読み取り専用、破壊的）の通知 | 成功 | 成功 |
| ワークロードにMCPのコマンド、ソケット、マウント、経路がない | 成功 | 成功 |
| brokerとgatewayの隔離と、互いの秘密を持たないこと | 成功 | 成功 |
| 期限切れ、過長な期限、スコープ違いのトークンの拒否 | 成功 | 成功 |
| トークンとTLSの鍵がワークロード、監査ログ、コンテナ設定に現れない | 成功 | 成功 |
| supervisor停止時のコンテナの後始末 | 成功 | 成功 |
| 同じ宣言からの再ビルドがビット単位で一致 | 成功 | 成功 |
| メモリ上限の変更が、その値だけに反映される | 成功 | 成功 |

- 不正な宣言12種はすべて評価時に拒否された。
- ゲートウェイの秘密とソケットをワークロードにマウントする、ゲートウェイを全インターフェースで待ち受ける、の2種の改変を加えると、検査は失敗した。
- brokerが止まるとゲートウェイも止まることは、MCPサーバの単体テストで確認した。

| 測定値 | Debian系 | RHEL系 | broker |
| --- | --- | --- | --- |
| イメージ（圧縮） | 30MB | 30MB | 4.2MB |
| イメージ（Dockerの表示） | 118MB | 112MB | 29.5MB |
| すべての言語処理系とAI CLIを含むイメージ（圧縮） | 1403MB | 1403MB | |
| コマンド1つの実行（起動から終了まで） | 0.25秒 | 0.25秒 | |
| ゲートウェイが使えるまで | 0.62秒 | 0.62秒 | |
| 待機中のメモリ（ワークロードは`sleep`だけ） | 約1.1MiB | 約1.1MiB | 各2.8〜3.8MiB |

- 表の値は開発環境（x86_64、4コア）のもの。時間は、イメージを読み込んだ後の5回の中央値である。
- メモリは`docker stats`の値で、brokerの列はbrokerとゲートウェイの各コンテナの値である。Dockerとホスト側の`socat`は含まない。
- 言語処理系ごとのサイズは[宣言の書き方](declaration.md#言語処理系)に示す。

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

- **Vibe Workへの実際の登録。** 到達経路が未決のため、現状は接続できない。認証方式の自動判定、関数の種別の表示、手動承認の動作を含む。公式の確認手順（`Accept`なしの`initialize`、認証済みのGET）に応答することは、MCPサーバの単体テストで確認した。
- **Mistralのモデルからのツールの呼び出し。** 代役のモデルとGeminiで確認した。自動検査は`curl`で行っている。公的な認証局の証明書は確認していない。
- ゲートウェイを長時間動かしたときの動作と、多数の同時接続。
- AI CLIからモデルへの接続と、実際の開発作業での言語処理系の動作。
- **Oracle CloudのARM64インスタンス。** 6GBメモリでの動作と性能。CIのARM64ランナーは別のクラウドの仮想マシンで、この条件を再現しない。
- RHEL本体とUBI。AlmaLinuxで代用した。
- Podman、rootless Docker、SELinuxが有効なホスト。
- リソース上限に達したときの挙動。

## 未実装

- 実際のOracle Cloudアクセスと、リソース区分の実体（コンパートメント名は仮の値）
- 承認の記録。承認はVibe Workで行われ、監査ログには実行だけが残る。
- 接続用トークンの期限と、無停止での交換。接続元の利用者も区別しない。
- 短命トークンの発行と更新。supervisorは渡されたファイルを検査して注入するだけである。
- 監査ログの改ざん防止とローテーション
- 外部接続の部分的な許可。宣言できる値は`none`だけである。
- 作業ディレクトリの永続化。`HOME`はコンテナ終了時に消える。
- GPU offload。[手順の案](gpu-offload.md)だけがあり、実行していない。

## 既知の制約

- ゲートウェイは`127.0.0.1`だけで待ち受けるため、クラウド上のVibe Workからは現状接続できない。到達経路は[未決事項](open-issues.md)である。
- supervisorを`kill -9`で止めると、後片付けが動かない。コンテナとゲートウェイの待ち受けが動き続け、`$XDG_RUNTIME_DIR`（未設定なら`/tmp`）の`sandnix.*/gateway-secrets/`に、TLSの鍵と接続用トークンのコピーが残る。ディレクトリは所有者だけが読める。次の手順で片付ける。

  ```sh
  pgrep -af sandnix-supervisor      # 動いているsupervisorがあれば、そのセッションは対象にしない
  s=/tmp/sandnix.XXXXXXXX           # 残ったセッションのディレクトリ
  pids=$(grep -lzxF "SANDNIX_SESSION=$s" /proc/[0-9]*/environ 2>/dev/null | cut -d/ -f3)
  ps -o pid,args -p "$(echo $pids | tr ' ' ,)"   # socatとdockerだけであることを確かめる
  kill $pids
  docker ps -aq --filter "label=sandnix.session=$s" | xargs -r docker rm -f
  rm -r "$s"                        # 上の2つが終わり、何も残っていないことを確かめてから
  ```
- Vibe Code CLIに環境変数で渡した接続用トークンは、CLIの`bash`ツールから読める。設定の`disabled_tools = ["bash"]`で無効にできる。
- 指定のGo 1.25系はサポートが終了している。nixpkgsでは`nixos-26.05`が1.25系を含む最後のリリースのため、これに固定した。イメージのビルドには修正版の1.25.14を使う。`go.mod`は指定どおり`go 1.25.0`である。
- supervisorはDockerを操作できるユーザーで動く。その権限はホストのrootに相当する。
- uid 65532は`/etc/passwd`に登録されていないため、`whoami`は失敗する。
