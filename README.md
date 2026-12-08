# 便签

一个用于文字和图片随手记录的原生 macOS 应用。Swift + AppKit，本地保存，无需账号或服务器。

## 功能

- 单窗口编辑，可折叠的便签列表，支持新建、切换和删除。
- 文字与图片混排，支持拖入、粘贴图片，以及图片后继续输入文字。
- 图片右下角圆点实时等比缩放。
- 顶部统一工具组：字号、加粗、圆点列表、数字列表。Command+B 切换加粗。
- 整个窗口可置顶，绿色图钉开启、灰色关闭，状态在重启后保留。
- 菜单栏入口：显示便签、隐藏窗口、退出。
- 关闭窗口不会退出应用；双击应用或菜单栏“显示便签”可找回窗口。

## 构建与安装

需要 macOS 14+、Apple Command Line Tools（Swift 6）以及 Python 3。

```sh
chmod +x scripts/*.sh
./scripts/build.sh
open dist/便签.app
```

本机安装：

```sh
./scripts/install-local.sh
```

安装脚本会将应用复制到 `/Applications/便签.app`，并在桌面创建“便签”替身。更新前请退出正在运行的便签。本地构建采用 ad-hoc 签名，尚未经过 Apple 公证。

## 数据

笔记（包含嵌入图片）保存在 `~/Library/Application Support/DesktopNotes/notes.json`。
名称更改不改变 bundle ID `local.personal.desktopnotes` 或数据位置，现有笔记和窗口偏好继续使用。
代码库不包含个人笔记、偏好设置、账号信息或编译缓存。

## 验证

```sh
python3 scripts/test-regressions.py
```

覆盖圆点与数字列表切换、回车续写与退出、图片缩放及 RTFD 保存。`Tests/` 是上游历史测试，部分引用了本项目已移除的双栏等功能，不能当作当前版本的测试入口。

## 来源与授权

本项目在 zianazari/sticky-notes 基础上修改，上游基线为 `6ffddd9fa8f36d247f8b1a6ecbea5f5e16050be1`。
上游原始说明保存在 `Reference/UPSTREAM_README.md`，原列表界面保存在 `Reference/LibraryController.swift`。
上游未提供明确 LICENSE；此处保留来源说明，不为上游代码附加新的许可证。公开分发、商业使用或再许可前，应与上游作者确认授权。

本仓库保存产品实现与构建资源；不将本地安装包和个人笔记一起上传。
