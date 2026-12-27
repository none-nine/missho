# 外から取ってきた部品

| ファイル | 中身 | 入手先 | 使い方の条件 | SHA-256 |
|---|---|---|---|---|
| `zxing-core-3.5.3.jar` | ZXing。QR コードを読む部品 | Maven Central の `com.google.zxing:core:3.5.3`（2026-12-25 に取得。公開されている SHA-1 と一致） | Apache License 2.0 | `8d8064c1636fdaef7189dd9055c7d59950a8940a12f2293956446ec3c109fd82` |

使うのは Missho:A のアプリ内カメラだけ。条件の全文は `../app/assets/apache-2.0.txt`。Kotlin の標準ライブラリ（Android Studio の付属品）もアプリに入り、同じ条件。どちらも、アプリの「アプリについて」→「オープンソースライセンス」で見られる。
