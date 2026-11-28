# TBT Mini Editor

macOS の常駐ミニテキストエディタです。起動中はメニューバーに `TBT` が残り、`Option+M` でエディタを表示します。ヘッダをドラッグするとウィンドウを移動でき、次に表示したときやアプリを再起動したときに位置が復元されます。

ヘッダをダブルクリックするとピン留めを切り替えます。ピン留め中はタイトルに `Pinned` と表示され、ほかのアプリに切り替えてもエディタが画面に残ります。

テキストはプロセスのメモリ上にだけ残ります。ウィンドウを閉じたり `Option+M` で隠したりしても内容は残りますが、アプリを終了すると消えます。

## Build

```sh
./scripts/build_app.sh
```

生成先:

```text
.build/TBT Mini Editor.app
```

## Run

```sh
open ".build/TBT Mini Editor.app"
```

初回起動時に、Mac のログイン項目への登録をアプリが行います。macOS が承認を求めたときや、自動起動をオフにしたいときは、「システム設定」→「一般」→「ログイン項目と機能拡張」で変更できます。

起動済みの状態で同じ `open` を実行すると、古いプロセスを終了して新しいプロセスで開き直します。プロセス内だけに残しているテキストはこの時点で消えます。

終了はメニューバーの `TBT` から `Quit TBT Mini Editor`、またはエディタ表示中に `Command+Q` です。

## Shortcuts

- `Option+M`: エディタの表示/非表示
- `Command+W`: エディタを隠す
- `Command+Z` / `Shift+Command+Z`: Undo / Redo
- `Command+X` / `Command+C` / `Command+V`: Cut / Copy / Paste
- `Command+A`: Select All
- `Command+F`, `Command+G`, `Shift+Command+G`: Find / Find Next / Find Previous

Find/Replace バーはマッチ箇所をすべて薄くハイライトし、現在のマッチを濃く表示します。`Regex` をオンにすると、検索語を正規表現として扱います。正規表現は行単位で評価されるため、`.` や `.*` は改行をまたぎません。置換欄では `$1`, `$2` のようなキャプチャ参照も使えます。
