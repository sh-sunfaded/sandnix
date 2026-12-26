# 宣言の書き方

sandnixのイメージ、隔離、制限、MCPの許可は、1つの宣言から作る。定義の正本は`modules/declaration.nix`である。知らない項目や範囲外の値があると評価が失敗し、イメージは作られない。

## 例

`flake.nix`の`declarations`を変更するか、別のflakeから`lib.mkSandnix`を呼ぶ。

```nix
sandnix.lib.mkSandnix {
  system = "aarch64-linux";
  declaration = {
    base = "debian";
    runtimes = [ "java" "python" ];
    aiClis = [ "codex" ];
    resources.memoryMiB = 3072;
    mcp.allowedTools = [ "ping" "workload_exec" ];
  };
}
```

結果の`supervisor`が起動コマンド、`workloadImage`がワークロードのイメージである。変更したら`tests/`の検査を実行する（[検証記録](verification.md#実行方法)）。

## 項目

| 項目 | 値 | 既定値 |
| --- | --- | --- |
| `base` | `debian`、`rhel` | なし（必須） |
| `runtimes` | `java`、`scala`、`python`、`nodejs`のリスト | 空 |
| `aiClis` | `codex`、`gemini`のリスト | 空 |
| `resources.cpus` | 1〜4 | 2 |
| `resources.memoryMiB` | 256〜5120 | 4096 |
| `resources.pids` | 16〜4096 | 512 |
| `network` | `none`のみ | `none` |
| `mcp.allowedTools` | `ping`、`oci_list_instances`、`oci_stop_instance`、`workload_exec`のリスト | `ping`、`oci_list_instances` |
| `mcp.execTimeoutSeconds` | 1〜90 | 60 |
| `oracle.nichikaCompartments` | コンパートメント名のリスト | `nichika`（仮の値） |
| `oracle.operationsCompartments` | コンパートメント名のリスト | `operations`（仮の値） |
| `oracle.tokenMaxLifetimeSeconds` | 60〜3600 | 3600 |

許可の考え方は[権限方針](access-policy.md)、ツールの仕様は[MCP接続契約](mcp-integration.md)を参照する。

## 言語処理系

`runtimes`に書いたものだけがイメージに入り、`PATH`の先頭に加わる。何も書かなければ、イメージに処理系は入らない。

| 値 | 内容 | イメージの増加（圧縮、x86_64） |
| --- | --- | --- |
| `java` | OpenJDK 21（GUIなし） | 約460MB |
| `scala` | Scala 3.3。専用のJDKを含むが、`java`コマンドは加わらない | 約590MB |
| `python` | Python 3.13。`pip`は含まない | 約90MB |
| `nodejs` | Node.js 24。`npm`は含まない | 約80MB |

- 複数を選ぶと、共通の部分は1つにまとまる。
- 外部接続がないため、PyPI、npm、Mavenなどからライブラリを取得できない。必要なものはNixの宣言に加える。
- `HOME`と`/tmp`は各256MiBで、セッションの終了で消える。

## AI CLI

| 値 | 内容 | イメージの増加（圧縮、x86_64） |
| --- | --- | --- |
| `codex` | Codex CLI | 約190MB |
| `gemini` | Gemini CLI | 約100MB |

- **現状は起動の確認までで、AIには接続できない。** `network`が`none`だけのため、モデルのAPIに届かない。外部接続の許可は[未決事項](open-issues.md)の1である。
- APIキーを書く項目はない。宣言の内容はNixストアに入り、ホストの全ユーザーが読めるためである。supervisorの環境変数にあるキーも、ワークロードには渡らない。
- 再配布できるライセンスのものだけを選べるようにした。固定したnixpkgsでは、Claude CodeとCrushは自由なライセンスではなく、Vibe Code CLIは不自由な依存を1つ含むため、対象外とした。

## 評価で拒否されるもの

評価の失敗は、項目名と受け付ける値を表示する。

- 一覧にない値（例: `runtimes = [ "cobol" ]`、`network = "host"`）と、範囲外の数値
- 存在しない項目名（書き間違いを含む）
- `oracle.nichikaCompartments`と`oracle.operationsCompartments`に同じ名前がある
- `oci_`で始まるツールを許可したのに、`oracle.nichikaCompartments`が空

拒否される例は`flake.nix`の`checks`にあり、`tests/reproduce.sh`が検査する。
