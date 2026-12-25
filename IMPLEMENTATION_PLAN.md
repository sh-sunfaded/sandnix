# sandnix 実装計画

設計書「sandnix 設計書」に準拠する。配布形は Linux コンテナイメージで、Nix の宣言を正本とし、AI が読み書き・検証できることを目標とする。制作はステージ0〜4に分け、各タスクは独立してコミットでき、テストが通る状態を保つ。

## 制作ステージ

- ステージ0: 設計確定
  - 成果物: 設計書と未決事項の整理
  - 完了条件: 宣言の正本、配布形、利用制約が確定している
- ステージ1: 宣言とイメージの骨格
  - 成果物: flakeと最小コンテナイメージ
  - 完了条件: 宣言からイメージをビルド・起動できる
- ステージ2: AI向け宣言
  - 成果物: 宣言スキーマ、再建・差分検証
  - 完了条件: AIが編集した宣言からイメージを再建・検査できる
- ステージ3: 拡張
  - 成果物: 言語処理系、AI CLI、分離・制限、GPU offload手順
  - 完了条件: 各拡張がオプトインで動作し、秘密情報が漏れない
- ステージ4: 最終検証
  - 成果物: 検証記録
  - 完了条件: 設計書の研究・検証項目を全件記録できる

## ファイル構造マップ

- `flake.nix`: inputsとoutputs
- `flake.lock`: 固定された依存関係
- `modules/base.nix`: 最小ユーザーランドとコンテナの基本設定
- `modules/declaration.nix`: AI が編集する宣言のスキーマと検証
- `modules/runtimes.nix`: オプトインの言語処理系
- `modules/ai-cli.nix`: AI CLIと秘密情報の扱い
- `modules/security.nix`: 分離とリソース制限
- `image/container.nix`: コンテナイメージのビルド
- `tests/smoke.sh`: スモーク検査
- `tests/reproduce.sh`: 再建と差分検証
- `docs/declaration.md`: 宣言の書き方
- `docs/gpu-offload.md`: Colab API連携の手順
- `docs/verification.md`: 検証結果の記録

## ステージ1: 宣言とイメージの骨格

### タスク1: flakeとコンテナイメージの骨格

- 狙い: 宣言からコンテナイメージをビルドする経路を確立する。
- 対象ファイル: `flake.nix`、`image/container.nix`、`modules/base.nix`。
- 変更内容: nixpkgsを固定し、aarch64-linuxとx86_64-linuxのoutputsを定義する。最小ベースモジュールとコンテナイメージのビルドを置く。
- 証明するテスト: REDはファイル不足でevalが失敗する状態。GREENは `nix flake show`、`nix eval`、コンテナイメージのビルドが成功する状態。

### タスク2: 最小ベースコンテナ

- 狙い: デスクトップなしの軽量コンテナを定義する。
- 対象ファイル: `modules/base.nix`、`image/container.nix`。
- 変更内容: 最小ユーザーランド、不要なサービスの無効化、CLI実行用のエントリポイントを定義する。
- 証明するテスト: REDはコンテナ起動や基本命令の実行が失敗する状態。GREENはaarch64-linuxのコンテナで起動と基本命令を確認できる状態。

## ステージ2: AI向け宣言

### タスク3: 宣言スキーマと検証

- 狙い: AIが編集できる宣言の形を固定する。
- 対象ファイル: `modules/declaration.nix`、`docs/declaration.md`。
- 変更内容: 言語処理系、AI CLI、リソース制限、秘密情報への参照を宣言できる形と、検証エラーを定義する。
- 証明するテスト: REDは不正な宣言が受理される状態。GREENは不正な宣言が拒否され、正しい宣言からイメージがビルドできる状態。

### タスク4: 再建と差分検証

- 狙い: 宣言の再現性とAI生成差分の適用可能性を検証する。
- 対象ファイル: `tests/reproduce.sh`、`docs/verification.md`。
- 変更内容: 宣言からの再建、パッケージ構成の比較、サンプル差分の適用と検査を定義する。
- 証明するテスト: REDは再建や差分適用が失敗する状態。GREENは同じ宣言から同じパッケージ構成が再建され、有効な差分が検査を通る状態。

## ステージ3: 拡張

### タスク5: 言語処理系とAI CLI

- 狙い: JVMなどをオプトインで追加し、AI CLIを動かす。
- 対象ファイル: `modules/runtimes.nix`、`modules/ai-cli.nix`。
- 変更内容: OpenJDKとScalaなどをモジュール化し、AI CLIを導入する。APIキーをイメージに含めない。
- 証明するテスト: REDは無効時に `java -version` やAI CLIのスモーク命令が失敗する状態。GREENは有効化後に両方が成功し、キーがイメージやログに含まれない状態。

### タスク6: 分離とリソース制限

- 狙い: 6GBで安全にワークロードを動かす。
- 対象ファイル: `modules/security.nix`、`tests/smoke.sh`。
- 変更内容: コンテナ分離、CPU/メモリ制限、外部接続遮断、ログ回転を定義する。
- 証明するテスト: REDはスモーク検査で制限や分離の欠落を検出する状態。GREENはコンテナでCPU/メモリ制限と外部接続遮断を確認できる状態。

### タスク7: GPU offload

- 狙い: GPU作業はColab APIに分担する。
- 対象ファイル: `docs/gpu-offload.md`、`modules/ai-cli.nix`。
- 変更内容: Colab API連携手順と秘密情報管理を定義する。
- 証明するテスト: REDは連携手順が無い状態。GREENはColab APIのスモーク命令が成功し、キーがイメージやログに含まれない状態。

## ステージ4: 最終検証

### タスク8: 最終検証

- 狙い: 設計書の研究・検証項目を全件確認する。
- 対象ファイル: `docs/verification.md`、`tests/smoke.sh`、`tests/reproduce.sh`。
- 変更内容: イメージサイズ、アイドルメモリ、起動時間、ARM64でのJVMとAI CLI、再現性、差分適用、分離の結果を記録する。
- 証明するテスト: REDは未実施項目が残る状態。GREENは全項目が成功し、測定値と証跡が `docs/verification.md` に記録されている状態。