# sandnix 実装計画

設計書「sandnix 設計書」に準拠する。sandnixはAIエージェント（にちか）がOracle Cloudのにちか用リソースを利用するためのLinux OSであり、配布形はLinuxコンテナイメージ。本体のLinuxはLinuxカーネルを共通基盤とし、RHEL系とDebian系を対象とする。NixはAIにとっての安定性、再現性、管理のしやすさを実現するための基盤技術として利用する。Oracle Cloudリソースは「にちか用」と「通常運用用」に分け、にちか側のリソースは、Vibe WorkのカスタムMCPコネクタから、ワークロードコンテナと分離したMCPサーバ経由でのみ利用する。

`sandnix`リポジトリはOS・イメージ・隔離と、MCPサーバのビルド・起動設定を担当し、`sandnix-mcp-server`リポジトリはGoのMCPサーバ本体を担当する。sandnixは固定コミットのMCPサーバソースからGoでビルドし、イメージに組み込む。両者の接続契約は、認証付きHTTPSゲートウェイ、ゲートウェイとbrokerをつなぐstdio、許可ポリシーファイル、短命トークン注入で定義する。

制作はステージ0〜4に分け、各タスクは独立してコミットでき、テストが通る状態を保つ。

## 制作ステージ

各ステージは「目的、成果物、完了条件、依存」をそろえる。ステージ0〜2はsandnix側の土台、ステージ3はsandnixとMCPサーバの統合、ステージ4は全件検証です。前のステージの完了を前提にしつつ、各タスクは独立してコミットでき、テストが通る状態を保ちます。

- ステージ0: 設計確定
  - 目的: Linuxカーネルを共通基盤にし、RHEL系とDebian系を対象にしたsandnixの範囲と、2リポジトリの責務を確定する。
  - 成果物: 設計書、Oracle Cloudリソースの区分、MCP権限方針、リポジトリ境界とMCP接続契約、未決事項の整理
  - 完了条件: 本体LinuxがLinuxカーネルを共通基盤とし、RHEL系とDebian系を対象とすること、Nixの役割、配布形、リソース区分、利用制約、sandnixとsandnix-mcp-serverの責務が確定している
  - 依存: なし
- ステージ1: Linuxカーネルを共通基盤にしたOSとイメージの骨格
  - 目的: Linuxカーネルを共通基盤にした最小のsandnixイメージを動かす。
  - 成果物: flakeとLinuxカーネルを共通基盤にした最小Linuxコンテナイメージ（RHEL系・Debian系）
  - 完了条件: RHEL系とDebian系の両方で、Linuxカーネルを共通基盤にしたsandnixとしてイメージをビルド・起動できる
  - 依存: ステージ0
- ステージ2: AI向け管理宣言
  - 目的: AIが宣言を編集してイメージを再建・検査できるようにする。
  - 成果物: 宣言スキーマ、再建・差分検証
  - 完了条件: AIが編集した宣言からOSイメージを再建・検査でき、Nixによる管理のしやすさを確認できる
  - 依存: ステージ1
- ステージ3: 拡張とMCP統合
  - 目的: 隔離、リソース制限、MCP接続、GPU offloadをオプトインで追加する。
  - 成果物: 言語処理系、AI CLI、隔離コンテナ、MCPサーバ、分離・制限、GPU offload手順
  - 完了条件: 各拡張がオプトインで動作し、にちか用と通常運用用が分離され、秘密情報が漏れない
  - 依存: ステージ2
  - 補足: MCPサーバ本体はsandnix-mcp-serverで実装し、sandnix側は固定コミットのビルドと起動設定を担当する。
- ステージ4: 最終検証
  - 目的: 設計書の研究・検証項目を全件確認する。
  - 成果物: 検証記録
  - 完了条件: RHEL系とDebian系で、Linuxカーネルを共通基盤にしたLinux OSとしての起動、Nixによる安定性と管理性、Oracle Cloudの二区分とMCP境界を含む設計書の研究・検証項目を全件記録できる
  - 依存: ステージ3

## ファイル構造マップ

### sandnix側

- `flake.nix`: inputsとoutputs
- `flake.lock`: 固定された依存関係
- `modules/base.nix`: Linuxカーネルを共通基盤にしたsandnixの最小Linuxユーザーランドとコンテナの基本設定。RHEL系とDebian系を対象とする。
- `modules/declaration.nix`: AIが編集するOS構成宣言のスキーマと検証
- `modules/runtimes.nix`: オプトインの言語処理系
- `modules/ai-cli.nix`: AI CLIと秘密情報の扱い
- `modules/security.nix`: 分離とリソース制限
- `modules/mcp.nix`: 固定コミットのMCPサーバソースからGoでビルドし、イメージに組み込むための設定
- `modules/oracle-access.nix`: にちか用Oracle Cloudアクセスの許可ポリシーと短命トークン注入
- `image/container.nix`: Linuxコンテナイメージのビルド
- `tests/smoke.sh`: 起動・分離の検査
- `tests/mcp-contract.sh`: `ping`、TLSと認証、allowlist、ワークロードからのMCP遮断、秘密情報の非混入の契約検査
- `tests/reproduce.sh`: OSイメージの再建と差分検証
- `docs/declaration.md`: OS構成宣言の書き方
- `docs/access-policy.md`: にちか用と通常運用用の権限方針
- `docs/mcp-integration.md`: sandnixとsandnix-mcp-serverの接続契約
- `docs/gpu-offload.md`: Colab API連携の手順
- `docs/verification.md`: 検証結果の記録

### sandnix-mcp-server側

- `go.mod`: Go 1.25.0と公式MCP Go SDK v1.9.1の固定
- `main.go`: brokerとゲートウェイのエントリポイント
- `server.go`、`policy.go`、`oracle.go`: broker（ツール、allowlist、トークン検査、Oracle Cloudアダプタ）
- `gateway.go`: 認証付きHTTPSゲートウェイ
- `*_test.go`: 単体テスト
- `README.md`: 使い方とsandnixとの関係
- `docs/sandnix-integration.md`: HTTPSゲートウェイ、許可ポリシー、トークン注入の接続契約

## ステージ1: Linuxカーネルを共通基盤にしたOSとイメージの骨格

### タスク1: flakeとLinuxコンテナイメージの骨格

- 狙い: Nixの宣言からsandnixのLinux OSイメージをビルドする経路を確立する。
- 対象ファイル: `flake.nix`、`image/container.nix`、`modules/base.nix`。
- 変更内容: nixpkgsを固定し、aarch64-linuxとx86_64-linuxのoutputsを定義する。Linuxカーネルを共通基盤にしたsandnixの最小Linux OSモジュールとコンテナイメージのビルドを置く。RHEL系とDebian系を対象とする。
- 証明するテスト: REDはファイル不足でevalが失敗する状態。GREENは `nix flake show`、`nix eval`、sandnixのLinuxコンテナイメージのビルドが成功する状態。

### タスク2: Linuxカーネルを共通基盤にした最小Linux OS

- 狙い: AIエージェントが利用するLinuxカーネルを共通基盤にした最小のLinux OSを定義する。RHEL系とDebian系を対象とする。
- 対象ファイル: `modules/base.nix`、`image/container.nix`。
- 変更内容: Linuxカーネルを共通基盤にし、RHEL系とDebian系のユーザーランドを対象に、デスクトップなしの最小構成、不要なサービスの無効化、CLI実行用のエントリポイントを定義する。
- 証明するテスト: REDはsandnixとして起動や基本命令の実行が失敗する状態。GREENはRHEL系とDebian系のaarch64-linuxコンテナでsandnixとして起動と基本命令を確認できる状態。

## ステージ2: AI向け管理宣言

### タスク3: OS構成宣言のスキーマと検証

- 狙い: AIが編集できるOS構成宣言の形を固定する。
- 対象ファイル: `modules/declaration.nix`、`docs/declaration.md`。
- 変更内容: 言語処理系、AI CLI、リソース制限、MCPの許可操作、Oracle Cloudアクセス範囲を宣言できる形と、検証エラーを定義する。
- 証明するテスト: REDは不正な宣言が受理される状態。GREENは不正な宣言が拒否され、正しい宣言からsandnixのOSイメージがビルドできる状態。

### タスク4: 再建と差分検証

- 狙い: NixによるOSイメージの再現性とAI生成差分の適用可能性を検証する。
- 対象ファイル: `tests/reproduce.sh`、`docs/verification.md`。
- 変更内容: OSイメージからの再建、パッケージ構成の比較、サンプル差分の適用と検査を定義する。
- 証明するテスト: REDはOSイメージの再建や差分適用が失敗する状態。GREENは同じ宣言から同じOS構成が再建され、有効な差分が検査を通る状態。

## ステージ3: 拡張とMCP統合

### タスク5: 言語処理系とAI CLI

- 狙い: JVMなどをオプトインで追加し、AI CLIを動かす。
- 対象ファイル: `modules/runtimes.nix`、`modules/ai-cli.nix`。
- 変更内容: OpenJDKとScalaなどをモジュール化し、AI CLIを導入する。APIキーをイメージに含めない。
- 証明するテスト: REDは無効時に `java -version` やAI CLIのスモーク命令が失敗する状態。GREENは有効化後に両方が成功し、キーがイメージやログに含まれない状態。

### タスク6: 分離とリソース制限

- 狙い: にちか用と通常運用用を分け、6GBで安全にワークロードを動かす。
- 対象ファイル: `modules/security.nix`、`modules/mcp.nix`、`modules/oracle-access.nix`、`tests/smoke.sh`、`tests/mcp-contract.sh`、`docs/access-policy.md`、`docs/mcp-integration.md`。
- sandnix-mcp-server側の対象ファイル: `main.go`、`server.go`、`policy.go`、`oracle.go`、`gateway.go`、各テスト、`go.mod`、`README.md`、`docs/sandnix-integration.md`。
- 変更内容: sandnix側ではコンテナ分離、CPU/メモリ制限、外部接続遮断、MCPサーバのビルド・起動設定、許可ポリシーファイル、TLS証明書と接続用トークンの受け渡し、短命トークン注入を定義する。MCPサーバ側ではHTTPSゲートウェイ、allowlist、監査ログ、にちか用Oracle Cloudアクセスを実装する。破壊的操作の承認はVibe Workの手動承認で行い、sandnix側は既定で拒否する。
- 証明するテスト: REDはスモーク検査で制限や分離、MCP接続契約の欠落を検出する状態。GREENはMCPサーバに認証付きHTTPSで接続でき、ワークロードからは接続できず、にちか用だけが利用でき、通常運用用へのアクセスが拒否され、CPU/メモリ制限、外部接続遮断、トークン非混入を確認できる状態。

### タスク7: GPU offload

- 狙い: GPU作業はColab APIに分担する。
- 対象ファイル: `docs/gpu-offload.md`、`modules/ai-cli.nix`。
- 変更内容: Colab API連携手順と秘密情報管理を定義する。
- 証明するテスト: REDは連携手順が無い状態。GREENはColab APIのスモーク命令が成功し、キーがイメージやログに含まれない状態。

## ステージ4: 最終検証

### タスク8: 最終検証

- 狙い: 設計書の研究・検証項目を全件確認する。
- 対象ファイル: `docs/verification.md`、`docs/access-policy.md`、`docs/mcp-integration.md`、`tests/smoke.sh`、`tests/mcp-contract.sh`、`tests/reproduce.sh`。
- 変更内容: RHEL系とDebian系で、Linuxカーネルを共通基盤にしたsandnixのLinux OSとしての起動、イメージサイズ、アイドルメモリ、起動時間、ARM64でのJVMとAI CLI、Nixによる再建再現性と管理のしやすさ、差分適用、Oracle Cloudリソースの二区分、sandnixとMCPサーバの接続契約、MCP境界、監査ログの結果を記録する。
- 証明するテスト: REDは未実施項目が残る状態。GREENは全項目が成功し、測定値と証跡が `docs/verification.md` に記録されている状態。`tests/mcp-contract.sh`も成功し、固定コミットのMCPサーバで`ping`、TLSと認証、allowlist、ワークロードからのMCP遮断、秘密情報の非混入を確認できる状態。