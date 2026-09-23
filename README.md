# TBT Mini Editor

macOS の常駐ミニテキストエディタです。起動中はメニューバーに `TBT` が残り、`Option+M` で今の画面の上にエディタを表示します。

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

起動済みの状態で同じ `open` を実行すると、古いプロセスを終了して新しいプロセスで開き直します。プロセス内だけに残しているテキストはこの時点で消えます。

終了はメニューバーの `TBT` から `Quit TBT Mini Editor`、またはエディタ表示中に `Command+Q` です。

## Shortcuts

- `Option+M`: エディタの表示/非表示
- `Command+W`: エディタを隠す
- `Command+Z` / `Shift+Command+Z`: Undo / Redo
- `Command+X` / `Command+C` / `Command+V`: Cut / Copy / Paste
- `Command+A`: Select All
- `Command+F`, `Command+G`, `Shift+Command+G`: Find / Find Next / Find Previous
