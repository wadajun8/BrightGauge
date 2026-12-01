# BrightGauge セットアップ手順（Ubuntu 版）

Ubuntu の上部バーに明るさの操作を足すための手順。全部で5段階、15分ほど（途中で1回再起動する）。
Ubuntu 22.04（GNOME 42）と 24.04 以降（GNOME 46 以降）の両方で同じ手順。

以下の `$` で始まる行は「端末」（Ctrl+Alt+T）に入力するコマンド。`$` は入力しない。
`sudo` のコマンドではパスワードを聞かれる。入力しても画面には何も出ないが、そのまま入力して Enter。

---

## 1. ddcutil を入れる（外付けモニターと話す道具）

```
$ sudo apt update
$ sudo apt install ddcutil
```

## 2. 自分のユーザーでモニターと話せるようにする

モニターとの通信（i2c）は、ふだんは管理者しか使えない。自分のユーザーでも使えるようにする。

```
$ sudo modprobe i2c-dev
$ echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf
$ sudo groupadd --system --force i2c
$ echo 'KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0660"' | sudo tee /etc/udev/rules.d/45-brightgauge-i2c.rules
$ sudo usermod -aG i2c $USER
```

- 1行目：通信の部品を今すぐ読み込む
- 2行目：次からは起動時に自動で読み込む
- 3〜4行目：「i2c」というグループを作り、そのグループなら通信できるようにする
- 5行目：自分をそのグループに入れる

ここで一度 **再起動** する。

## 3. モニターと話せるか確かめる

```
$ ddcutil getvcp 10
```

- `VCP code 0x10 (Brightness): current value = 50, max value = 100` のように出れば成功（数字はモニターのメニューの明るさと同じになる）
- 出ない場合は、まず `ddcutil detect` を実行して、出てきた文を、AI（Claude など）に見せて原因を聞く
- GPU が NVIDIA（公式ドライバー）で `ddcutil detect` にモニターが出てこないときだけ、次を実行して再起動する

```
$ echo 'options nvidia NVreg_RegistryDwords=RMUseSwI2c=0x01;RMI2cSpeed=100' | sudo tee /etc/modprobe.d/nvidia-i2c.conf
$ sudo update-initramfs -u
```

## 4. 拡張機能を入れる

1. 端末で、このリポジトリを取ってきて install.sh を実行する（git がなければ `sudo apt install git` で入れる）

```
$ git clone -b ubuntu https://github.com/wadajun8/BrightGauge.git ~/BrightGauge
$ bash ~/BrightGauge/GNOME/install.sh
```

2. 「インストールしました」と出たら、いったん **ログアウトしてログインし直す**
3. 上部バーにモニターのマークと「50%」のような数字が出ていなければ、次で有効にする

```
$ gnome-extensions enable brightgauge@local
```

## 5. 動作確認

1. **上部バーにマークと数字が出るか**（いちばん大事）：数字がモニターのメニューの明るさと同じならよい
2. **ホイール**：上部バーのマークの上でホイールを回すと、数字が 5 ずつ変わり、モニターも追いかけて変わるか
3. **Shift＋ホイール**：1 ずつ変わるか
4. **クリック**：メニューが開き、「BRIGHTNESS」とマーク、スライダーが出るか。スライダーを動かすとモニターが変わるか

ノートPCで、内蔵画面と外付けの両方を映しているときは、次も試す。

5. メニューのマークが2つ並び、操作している方が白くなっているか
6. ノートPCのマークを押すと内蔵画面に切り替わり、もう一度押すと両方、両方のときにモニターのマークを押すと外付けだけに戻るか
7. 内蔵画面を操作中に Fn キーで明るさを変えると、数字がすぐ追いかけるか

### うまくいかないとき
| 様子 | 考えられる原因と対処 |
|---|---|
| 上部バーに何も出ない | `gnome-extensions info brightgauge@local` の結果を、AI（Claude など）に見せて原因を聞く |
| 数字が「--%」のまま | 外付けと話せていない。手順3 の `ddcutil getvcp 10` を試す |
| ホイールの反応がもたつく | 22.04 の ddcutil は1回の通信に時間がかかる。下の設定で `"step": 10` にすると送る回数が減る |
| エラーの中身を見たい | `journalctl -f -o cat /usr/bin/gnome-shell` を実行したまま操作し、`BrightGauge` を含む行を、AI（Claude など）に見せて原因を聞く |

---

## あとから変えるとき

### 動きの数値を変える（任意）
`~/.config/brightgauge/config.json` を作ると、最初の値を変えられる。書いた項目だけが変わる。変えたらログアウト・ログインし直す。

```
{
  "step": 5,
  "fineStep": 1,
  "extReadSeconds": 60,
  "holdMs": 2000
}
```

モニターが2台以上あるなどで ddcutil に番号を指定したいときは `"ddcutilExtraArgs": ["--bus", "6"]` のように書く（番号は `ddcutil detect` で分かる）。

### 新しい版に入れ替えるとき
`git -C ~/BrightGauge pull` で新しい版を取ってきてから、手順4 をもう一度行う（install.sh は上書きする）。

### Ubuntu を 24.04 以降に上げたとき
手順4 をもう一度行う。install.sh が GNOME のバージョンを見て、新しい形式の方を入れ直す。

### やめるとき

```
$ gnome-extensions disable brightgauge@local
$ rm -r ~/.local/share/gnome-shell/extensions/brightgauge@local ~/.config/brightgauge
```
