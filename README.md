# ADB QRペア

Android のワイヤレスデバッグを、QRコードでペア設定して接続する Mac アプリです。Android Studio を開かずに使えます。

## 必要なもの

- macOS 14 以上
- Xcode またはコマンドラインツール(`swiftc` を使います)
- Android SDK Platform-Tools(`~/Library/Android/sdk/platform-tools/adb`)
- Mac と同じ Wi-Fi につないだ、ワイヤレスデバッグに対応する端末(Android 11 以上)

## インストール

```bash
./build.sh
```

`~/Applications/ADB QRペア.app` を作り直し、デスクトップにリンクを置きます。

## 使い方

1. 端末で「開発者向けオプション」の「ワイヤレスデバッグ」をオンにします。
2. 「ADB QRペア」を起動します。
3. 端末の「QRコードによるデバイスのペア設定」で、表示されたQRコードを読み取ります。

- QRコードは2分で期限が切れます。「QRコードを作り直す」で更新してください。
- ペア設定済みの端末は「ペア済みの端末に接続」でつなげます。
- 初回に macOS が「ローカルネットワーク」の許可を求めたら、許可してください。
- 接続で `No route to host` が出た場合は、adb サーバーを自動で起動し直します。「adbを再起動」でも起動し直せます。再起動すると、Android Studio などの接続も一度切れます。

QRコードに含まれるパスワードは表示のたびに作り直し、保存しません。

## ライセンス

[MIT License](LICENSE)
