<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="80" height="80" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>今天学了多久？这周的时间花在哪门课、哪个项目上？</strong></p>
<p align="center">Chronicle 在 Mac 菜单栏里自动记录。无需开计时器，也不用每天整理。</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>下载 Mac 版</strong></a>
  &nbsp; · &nbsp; <a href="README.md">English</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.1.md">更新说明</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">估算原理</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">隐私与权限</a>
</p>

> **安装前请留意**　[1.2.1](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.1) 已用 Developer ID 签名，尚未通过 Apple 公证。在我们的测试中，Gatekeeper 拦截了这份安装包。请先核对校验值，阅读 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-zh-Hans-dark.png">
    <img src="docs/images/overview-zh-Hans.png" width="804" alt="时间概览显示学习与练习 3 小时 40 分、项目工作 2 小时 10 分。下方按小时、课程与活动类型列出明细。">
  </picture>
</p>
<p align="center"><sub>示例记录 · ST447 占了 1 小时 30 分，Atlas 项目用了 2 小时 10 分。</sub></p>

## 这一天，3 小时 40 分是怎么算出来的？

上午 9 点到 10 点半读 **ST447** 讲义，11 点到中午学**机器学习**，下午又看了 40 分钟**量子力学**。这三段合计 3 小时 10 分。再加上用 Anki 练习的 30 分钟，就是概览里的 3 小时 40 分。

| 在概览里看到的数字 | 计算方式 | 示例时长 |
| --- | --- | ---: |
| 学习与练习 | 课程与研究 + 练习 | **3 小时 40 分** |
| 项目工作 | Atlas 项目的活动 | 2 小时 10 分 |
| 学习与项目合计 | 学习与练习 + 项目工作 | **5 小时 50 分** |
| 深度工作 | 课程与研究 + 项目工作 | 5 小时 20 分 |

每一秒只归入一种活动。上表按不同方式合计，同一段时间会出现在多个合计里。比如读讲义的 90 分钟，既计入学习，也计入深度工作。这里的「深度工作」按活动类型划分，无法衡量专注程度。回邮件归入「日常事务」，休闲、空闲和未分类时间也各自列出。

<details>
<summary>点开「课程与研究」，看看这三段记录</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/records-zh-Hans-dark.png">
    <img src="docs/images/records-zh-Hans.png" width="660" alt="三条课程记录及其应用、标题、起止时间和分类依据，均为示例数据">
  </picture>
</p>

在主窗口按 **⌘0** 打开「时间概览」，点数字、柱形或课程名核对时段。分类有误时，点未复盘记录旁的「修改」，可以只改这一条，也可以记住同一应用里完全相同的标题。
</details>

## 设置一次，一个月后再来看

1. **让 Chronicle 留在菜单栏。** 完成首次设置，勾选「登录时启动 Chronicle」。关闭主窗口后会继续记录，退出应用就会停止。
2. **选择记录的内容。** 默认只记录前台应用和时间。想区分同一浏览器里的不同课程，可以在「设置 → 隐私」里添加信任的应用，打开「记录所选应用的窗口标题」，选择「完整标题」，并允许辅助功能访问。完整标题可能包含私人信息。「隐私指纹」能匹配相同标题，无法读出新课名。
3. **想看时再打开。** 点菜单栏里的 Chronicle 图标看今天的学习时长，打开概览按天、周、月或年查看。想写周报，切到「周」并点「周报素材」。预览按课程和日期汇总，省略窗口标题和私人笔记。分享前请核对课程、项目和应用名称。

**一周从哪天算起？** 概览和周报素材跟随 Mac 的每周起始日。「导出」里的每周总结固定从周一算到周日。对照时请先看预览上方的日期。

**离开电脑时**，默认前 5 分钟仍可能计入当前应用。媒体播放或「保持活跃」规则可能延长这段时间。锁屏或暂停记录可以立即结束计时。短暂空闲后又回到同一份资料时，Chronicle 可能把间隔算作阅读。可以在「时长怎么算？」里关闭这项估算。

**在电脑以外做的事**可以用「补记时间」添加，和笔记一起在「待复盘」里整理。补记的时间不计入概览。概览只统计这台 Mac 上保留的自动记录，缺失的时段会留白。

## 安装和数据

支持 macOS 14 及以上，兼容 Apple 芯片和 Intel。从[发布页](https://github.com/0boluan0/Chronicle/releases/latest)下载 DMG 和对应的 `.sha256` 文件。在这两个文件所在的目录运行以下命令，核对文件是否与发布版本一致。

```sh
shasum -a 256 -c Chronicle-v1.2.1.dmg.sha256
```

升级前请先备份并退出 Chronicle。确认来源和安装风险后，打开磁盘映像，把 Chronicle 拖到「应用程序」。

Chronicle 不截屏、不记录按键内容、不索引文档，也不会上传活动历史。本机数据库使用 SQLCipher 加密，密钥保存在钥匙串里。换 Mac 前，在「设置 → 隐私」中创建并验证便携式档案，单独保管口令。导出的 Markdown 和 CSV 是普通文件，请留意保存位置。

[备份与恢复](docs/data-safety.md) · [升级指南](docs/migrations-and-upgrades.md) · [开发与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE) · [第三方声明](Chronicle/Resources/ThirdPartyNotices.md)
