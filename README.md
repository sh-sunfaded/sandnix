# sandnix

AIエージェントに作業させるための、隔離されたLinux環境です。Nixで構成を宣言し、コンテナイメージとしてビルドします。

AIはコンテナの中でコマンドを実行できますが、外部のネットワークや認証情報には触れません。コマンドの受け渡しは、コンテナの外で動くMCPサーバー([sandnix-mcp-server](https://github.com/sh-sunfaded/sandnix-mcp-server))が受け持ちます。

> **研究用の試作です。** Oracle Cloudの操作は模擬で、実際のクラウドにはつながりません。

## 特徴

- **隔離**: 非root、書き込み禁止のルート、外部通信の遮断が既定です
- **許可した操作だけ**: 許可リストにない操作はすべて拒否し、実行した操作をログに残します
- **作り直せる**: NixのファイルからDebian系とRHEL系のイメージを再現できます
- **必要なものだけ入れる**: Java、Scala、Python、Node.js、Codex CLI、Gemini CLIを選んで追加できます

## 動かし方

Nix(flakesを有効にしたもの)とDockerが必要です。x86_64とARM64で動作を確認しています。

```sh
git clone https://github.com/sh-sunfaded/sandnix
cd sandnix
nix run path:.#supervisor-debian -- sleep infinity
```

`path:` は省略できません。この例で動くのは隔離コンテナだけです。AIをつなぐには、TLS証明書と接続トークンを用意してMCPサーバーも起動します。手順は[MCPの接続方法](docs/mcp-integration.md#起動)にあります。

検査は次のとおりです。

```sh
tests/smoke.sh
tests/mcp-contract.sh
```

## 制限

- MCPサーバーに接続できるのは、同じマシンのクライアントだけです。クラウド上のVibe Workからは使えません。
- 作業ファイルは、セッションが終わると消えます。
- コンテナの外に通信できないため、パッケージの追加や `git clone` はできません。AI CLIもモデルに接続できません。

## ドキュメント

- [設計書](docs/design.md)
- [構成の宣言](docs/declaration.md): 言語やリソース上限の指定
- [許可ポリシー](docs/access-policy.md)
- [検証記録](docs/verification.md)
- [未決事項](docs/open-issues.md)
