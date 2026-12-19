# skk-dcomp-ext

DDSKK の▽モードで、長い単語の表記を最大3件まで表示します。
たとえば個人辞書に「たんごへんかん /単語変換/」があり、直前の文章に
「単語変換」があれば、`▽た` で「単語変換」を選べます。
カタカナ語は個人辞書に登録しなくても、本文に「メリット」があれば
`▽め` から補完できます。

## 設定

Emacs 29 以降と DDSKK を使います。入力時に zenz や Python は不要です。

```elisp
(add-to-list 'load-path (expand-file-name "~/src/skk-dcomp-ext"))
(with-eval-after-load 'skk
  (require 'skk-dcomp-ext)
  (add-hook 'skk-mode-hook #'skk-dcomp-ext-mode))
```

すでに SKK を使っているバッファでは、`M-x skk-dcomp-ext-mode` で切り替えます。
有効な間は、そのバッファで標準の動的補完を止め、`skk-dcomp` の複数候補表示を使います。
`skk-pre-henkan` は不要です。

## 使い方

- 送りなしの読みをひらがなで1〜3文字入力します。
- `TAB` で次の候補を選びます。最後の候補の次は元の読みに戻ります。
- 続けて入力するか `C-j` を押すと、選んだ表記で確定します。
- `SPC` は選択中でも元の読みを通常変換します。
- 候補がないときの `TAB` は従来の補完キーとして使えます。

## 候補と履歴

残りの入力がローマ字でおよそ5打鍵以上の語を対象にします。
1文字目では、同じバッファで読みの直前から最大1万文字をさかのぼり、
個人辞書にある表記とカタカナの連続を探します。近くにある語が優先です。
2文字目からは、ほかのバッファを含む最近の入力履歴と個人辞書も使います。

履歴には確定した語、補完で選んだ語、`q` で変換したカタカナ語や
カタカナモードを `q` で抜けたときの直前の語を最大200件まで保持します。
履歴は Emacs の終了時に消えます。`M-x skk-dcomp-ext-clear-history` でも消せます。
本文や DDSKK の個人辞書はそのまま残ります。

`M-x customize-group RET skk-dcomp-ext RET` で調整できます。

| 変数 | 初期値 | 用途 |
| --- | ---: | --- |
| `skk-dcomp-ext-min-keys` | 5 | 残り打鍵数の下限 |
| `skk-dcomp-ext-limit` | 3 | 表示する候補数の上限 |
| `skk-dcomp-ext-lookback` | 10000 | 本文をさかのぼる文字数 |
| `skk-dcomp-ext-history-size` | 200 | 共有する履歴の件数。0で共有を停止 |

## 開発

`make test DDSKK_DIR=/path/to/ddskk` でバイトコンパイル、checkdoc、
ERT と Python のテストを実行します。DDSKK の自動読み込み設定を含む
ディレクトリを指定してください。テストにモデルは不要です。

予測の精度と打鍵数を調べた実験は [ROADMAP](docs/ROADMAP.md) にまとめました。
