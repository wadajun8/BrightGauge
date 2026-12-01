# BrightGauge

外付けモニターとノートPCの内蔵画面の明るさを、マウスのホイールとクリックで変えるデスクトップウィジェットです。

**このブランチ（`windows`）は Windows 版（Rainmeter スキン）です。** Ubuntu 版（GNOME 拡張機能）は [`ubuntu` ブランチ](../../tree/ubuntu) にあります。

| ふだん | マウスを乗せたとき | 両方を操作中 |
| --- | --- | --- |
| ![ふだんの状態](images/normal.png) | ![操作中](images/active.png) | ![両方を操作中](images/both.png) |

ふだんは灰色で控えめに置いておき、触ったときだけ白くはっきり表示されます。

## できること

| 操作 | 動き |
| --- | --- |
| ホイールを回す | 1ノッチで 5% ずつ明るさが変わる |
| Shift を押しながらホイール | 1% ずつ変わる |
| ゲージをクリック | その位置の明るさになる。そのままドラッグでも動く |
| モニターのマークをクリック | 操作する画面を切り替える |
| 右クリック | 「今すぐ読み直す」「常駐プログラムを起動し直す」 |

外付けモニターとノートPCの内蔵画面の両方を映しているときは、マークが2つ並びます。

- 押したマークの画面を操作する
- 同じマークをもう一度押すと、両方いっしょに操作する
- 両方のときにマークを押すと、その画面だけに戻る

## しくみ

- 外付けモニターは **DDC/CI** で、モニター本体の明るさ（本体のボタンで変えるのと同じ値）を直接変えます。PC 側で画面の色を暗く見せる方式（ガンマ方式）は使いません。
- ノートPCの内蔵画面は、Windows 標準の仕組み（WMI）で変えます。
- Windows 版では、Rainmeter だけではモニターと通信できないため、PowerShell の常駐プログラム（`Skin/@Resources/BrightGauge-helper.ps1`）が明るさを読み書きします。スキンとは `%APPDATA%\Rainmeter\BrightGauge\` の小さなテキストファイルでやりとりします。Windows に最初から入っている機能だけを使います。

## Rainmeter とは

[Rainmeter](https://www.rainmeter.net/) は、Windows のデスクトップに、時計やメーターなどの小さな部品（スキン）を置ける無料・オープンソースのソフトです。このウィジェットは、Rainmeter のスキンとして動きます。先に Rainmeter を入れておいてください。

- [はじめかた（Getting Started）](https://docs.rainmeter.net/manual/getting-started/)：入れ方と基本の使い方（英語）
- [公式マニュアル](https://docs.rainmeter.net/)：スキンの書き方（英語）

## 動く環境

- Windows 10 / 11 と [Rainmeter](https://www.rainmeter.net/)
- 外付けモニターは DDC/CI に対応したもの

## インストール

[docs/setup-windows.md](docs/setup-windows.md)

## ファイル構成

```
BrightGauge/
├ Skin/                         Windows 版（Rainmeter スキン）
│ ├ BrightGauge.ini             部品の定義と、変えてよい数値（[Variables]）
│ ├ BrightGauge.lua             表示と操作の計算
│ └ @Resources/
│   └ BrightGauge-helper.ps1    明るさを読み書きする常駐プログラム
├ docs/                         セットアップ手順
└ images/                       スクリーンショット
```

## 作り方

AI（Claude）と一緒に作りました。作り始める前に、AI から1問ずつ質問を受けて仕様を決めています。

## ライセンス

[MIT License](LICENSE)
