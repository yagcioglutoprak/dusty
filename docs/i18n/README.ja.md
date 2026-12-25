<div align="center">

<img src="../../Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**実際に戻ってくる容量を教えてくれる Mac クリーナー。**

無料でオープンソース。メニューバーに常駐します。

[English](../../README.md) · [简体中文](README.zh-CN.md) · **日本語** · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Русский](README.ru.md)

<br>

<img src="../screenshots/demo.gif?v=5" width="480" alt="Dusty">

</div>

## ひと目でわかる特長

- **本当の数字。** Mac では多くのファイルがディスク上の領域を共有しています。Dusty はフォルダの見かけの大きさではなく、ディスクに戻る容量を数えます。
- **必要な量を伝えるだけ。** 「50 GB 空ける」と伝えれば、なくなっても困りにくいものから選び、先に見せてから 50 GB で止まります。
- **使用中のものには触れません。** 決まったアプリだけでなく、どのプログラムが使っていても残します。
- **その後どうなるかを示します。** 自動で戻る、再ダウンロードされる、再ビルドされる、戻らない、を項目ごとに表示します。
- **30 秒間は取り消せます。** ワンクリックですべて元の場所に戻ります。
- **触れるのは不要ファイルだけ。** 誰でも読める固定のフォルダ一覧からしか削除しません。書類、写真、メールには届きません。
- **無料です。** MIT ライセンス、アカウント不要、テレメトリなし。

## インストール

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

または[最新リリース](https://github.com/yagcioglutoprak/dusty/releases/latest)から `Dusty.dmg` をダウンロードしてください。Apple の署名と公証済みです。macOS 13 以降が必要で、自動で更新されます。

## 数字が違う理由

開発者の Mac では、`pnpm` のストアは 8.2 GB に見えます。削除しても戻るのは 0.3 GB です。プロジェクトが同じブロックを使っているからです。`uv` のキャッシュは 26 GB に見えて、戻るのは 7.8 GB です。Dusty は、ほかの誰も使っていないブロックを APFS に尋ね、同じフォルダを二度数えません。

## 掃除できるもの

| リスト | 内容 | 掃除のあと |
| --- | --- | --- |
| **安全に掃除できるもの** | アプリとブラウザのキャッシュ、Chromium 製アプリ（Slack、Discord、VS Code など）、ログ | アプリが自動で作り直します |
| **開発用ファイル** | Xcode、npm、Yarn、pnpm、pip、uv、Cargo、Go、Homebrew、Gradle、CocoaPods、テスト用ブラウザ、JetBrains、Android Studio など | 必要なときに再ダウンロードまたは再ビルドされます |
| **自分で決めるもの** | ゴミ箱、古いインストーラ、シミュレータ、Xcode アーカイブ、AI モデル、Time Machine スナップショット、古いプロジェクトのビルドフォルダ | 最初は何も選択されていません |

## ターミナル

```bash
dusty scan              # 消せるものを表示
dusty free 20GB         # 20 GB 空ける計画を表示（削除しません）
dusty free 20GB --yes   # 実行する
```

詳細、安全のルール、よくある質問は[英語版 README](../../README.md) をご覧ください。
