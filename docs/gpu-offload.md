# GPU処理の分担（Google Colab）

GPUが必要な処理をGoogle Colabで動かす手順の案である。**まだ一度も実行していない。** 開発環境にColabの認証情報がなく、sandnixのワークロードには外部接続もない。以下は、Googleの[Colab CLI](https://github.com/googlecolab/google-colab-cli)と[Colab API](https://developers.google.com/colab/api/reference/rest)の公式文書（2026-12-26時点）に基づく。

## 方針

- **Colabへの接続は、ワークロードコンテナの外で人間が行う。** ワークロードは外部に接続できず、認証情報も持たない。
- にちかはワークロードでスクリプトを用意し、人間が内容を確かめてから実行する。
- MCPのツールにはしていない。Colabの認証情報をどこに置くか、費用の上限をどうするかが決まっていないためである。

Colab APIには実行環境（runtime）の作成と削除があるが、`v1beta`である。スクリプトの実行とファイルの受け渡しまで行える公式のColab CLIを使う。

## 手順

人間が自分の端末（LinuxかmacOS）で行う。

1. 導入して、動作確認用のスクリプトを作る。

   ```sh
   uv tool install google-colab-cli
   printf 'import torch\nprint("gpu:", torch.cuda.is_available())\n' > gpu-smoke.py
   ```

2. T4 GPUで実行する。初回はブラウザでGoogleアカウントの認証を求められる。`colab run`は、終わると実行環境を解放する。

   ```sh
   colab run --gpu T4 gpu-smoke.py
   ```

   `gpu: True`と表示されれば成功である。

3. 実行環境が残っていないことを確かめる。残っていれば`colab stop -s 名前`で止める。

   ```sh
   colab sessions
   ```

結果のファイルを受け取る処理では、`colab new`、`colab exec`、`colab download`、`colab stop`を順に使う。

## 秘密情報

- `~/.config/colab-cli/`にはセッションのトークンが保存される。OAuthのトークンも手元に残る。どちらもリポジトリ、イメージ、宣言、ワークロードに入れない。
- 使い終わったら`colab logout`で消す。
- `colab auth`と`colab drivemount`は、実行環境にGoogle CloudやDriveの権限を渡す。動作確認では使わない。
- スクリプトと渡すファイルはGoogleに送られる。接続用トークンや短命トークンを含めない。

## 決まっていないこと

[未決事項](open-issues.md)の17である。

- 使うGoogleアカウントと、費用（計算ユニット）の上限
- 人間が毎回実行するか、brokerの外に専用の仲介を置いてツールにするか
- Colabに送ってよいデータの範囲
