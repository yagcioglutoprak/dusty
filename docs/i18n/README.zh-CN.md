<div align="center">

<img src="../../Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**告诉你真正能腾出多少空间的 Mac 清理工具。**

免费开源，常驻菜单栏。

[English](../../README.md) · **简体中文** · [日本語](README.ja.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Русский](README.ru.md)

<br>

<img src="../screenshots/demo.gif?v=5" width="480" alt="Dusty">

</div>

## 一眼看懂

- **真实的数字。** Mac 上很多文件共用磁盘空间。Dusty 计算的是磁盘能收回多少，而不是文件夹看起来有多大。
- **告诉它你需要多少。** 说“腾出 50 GB”，Dusty 会挑出你最不会想念的内容，先给你看，够 50 GB 就停。
- **正在使用的文件不动。** 不管是哪个程序在用，而不只是名单上的几个应用。
- **说明之后会怎样。** 每一项都有标注：会自动恢复、需要时重新下载、需要时重新构建，或不会恢复。
- **30 秒内可以反悔。** 点一下，一切回到原处。
- **只能碰垃圾。** 只从一份任何人都能查看的固定文件夹清单中删除。文稿、照片和邮件都碰不到。
- **完全免费。** MIT 许可证，无需账号，没有遥测。

## 安装

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

或从[最新版本](https://github.com/yagcioglutoprak/dusty/releases/latest)下载 `Dusty.dmg`。已由 Apple 签名和公证。需要 macOS 13 或更高版本，会自动更新。

## 为什么数字不一样

在开发者的 Mac 上，`pnpm` 的存储看起来有 8.2 GB，删除后只能收回 0.3 GB，因为各个项目用的是同一批磁盘块。`uv` 的缓存看起来有 26 GB，实际能收回 7.8 GB。Dusty 会向 APFS 询问哪些块没有别人在用，也不会把同一个文件夹算两次。

## 能清理什么

| 列表 | 包含内容 | 清理之后 |
| --- | --- | --- |
| **可安全清理** | 应用和浏览器缓存、基于 Chromium 的应用（Slack、Discord、VS Code 等）、日志 | 应用会自己重新生成 |
| **开发文件** | Xcode、npm、Yarn、pnpm、pip、uv、Cargo、Go、Homebrew、Gradle、CocoaPods、测试浏览器、JetBrains、Android Studio 等 | 需要时重新下载或构建 |
| **由你决定** | 废纸篓、旧安装包、模拟器、Xcode 归档、AI 模型、时间机器快照、旧项目的构建文件夹 | 默认什么都不勾选 |

## 命令行

```bash
dusty scan              # 查看哪些可以清理
dusty free 20GB         # 制定腾出 20 GB 的计划，不删除任何东西
dusty free 20GB --yes   # 执行
```

更多细节、安全规则和常见问题请看[英文 README](../../README.md)。
