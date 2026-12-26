<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="76" height="76" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>今天学了多久？哪门课花的时间最多？</strong></p>
<p align="center">Chronicle 在 Mac 菜单栏里自动记录用时，按课程、练习和项目汇总。<br>不用开计时器，也不用每天回来打卡。</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>下载 Mac 版</strong></a>
  &nbsp; · &nbsp; <a href="README.md">English</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.2.md">新版变化</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">估算原理</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">隐私与权限</a>
</p>

> **安装提醒**　[1.2.2](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.2) 已用 Developer ID 签名，尚未通过 Apple 公证。测试中 Gatekeeper 阻止了应用打开。请先查看发布页的验证结果和 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-zh-Hans-dark.png">
    <img src="docs/images/overview-zh-Hans.png" width="804" alt="示例时间概览。学习与练习 3 小时 40 分，项目工作 2 小时 10 分。课程列表、活动占比和每小时用时都来自同一天。">
  </picture>
</p>
<p align="center"><sub>示例数据　·　4 月 14 日，周二　·　共记录 7 小时 05 分，含 10 分钟空闲</sub></p>

## 这 3 小时 40 分，花在了哪儿？

上午读了 **90 分钟 ST447** 讲义，又学了 1 小时机器学习。下午用 40 分钟看量子力学，最后花 30 分钟用 Anki 练习。加起来正好是 **3 小时 40 分**。

这天还花了 2 小时 10 分做 Atlas 项目。要看学习和项目一共用了多久，直接看「学习与项目合计」就行。

| 想看什么 | 这一天怎么算 | 用时 |
| --- | --- | ---: |
| 学习与练习 | 课程与研究 + Anki | **3 小时 40 分** |
| 项目工作 | Atlas | 2 小时 10 分 |
| 学习与项目合计 | 课程与研究 + Anki + Atlas | **5 小时 50 分** |
| 深度工作 | 课程与研究 + Atlas | 5 小时 20 分 |

每一秒只归入一种活动。圆环里还包括回邮件等日常事务、休闲、未分类和空闲时间。上表的合计有重叠，比如读讲义同时计入学习和深度工作。「深度工作」按活动类型划分，不能衡量专注程度。

<details>
<summary><strong>展开「课程与研究」的三条记录</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/records-zh-Hans-dark.png">
    <img src="docs/images/records-zh-Hans.png" width="660" alt="三段课程记录。每条都列出起止时间、课程、应用、分类依据和时长。">
  </picture>
</p>

在主窗口按 **⌘0** 打开「时间概览」。点课程名、时长或柱形，查看对应时段。点圆环中心可以查看全部记录。

如果某条未复盘的记录分错了类，点「修改」。可以只改这一条，也可以勾选「以后也这样分类」，让 Chronicle 在同一应用里遇到完全相同的标题时沿用这条规则。

</details>

## 设置一次，月底再看

1. **让它留在菜单栏。** 首次设置时勾选「登录时启动 Chronicle」。关闭主窗口后仍会记录，退出应用就会停止。
2. **决定要不要记录标题。** 默认按应用和时间统计。想把 Safari 里的 ST447 从其他网页里分出来，可以在「设置 → 隐私」中添加浏览器，打开「记录所选应用的标题」，选择「完整标题」，并允许辅助功能访问。标题可能含私人内容，请只添加信任的应用。「隐私指纹」能匹配相同标题，无法从中读出新课名。
3. **想看时再打开。** 点菜单栏图标看今天的学习时间，在概览里按天、周、月或年查看。写周报时，选「周 → 周报素材」，就能按课程和日期整理用时。复制的文本省略了窗口标题和私人笔记。分享前请核对课程、项目和应用名称。

<details>
<summary><strong>离开电脑、静静读书、跨周查看时，怎么算？</strong></summary>

**离开电脑。** 默认情况下，离开未锁屏的电脑 8 分钟，前 5 分钟可能仍计入当前应用，后 3 分钟算空闲。媒体播放或「保持活跃」规则可能延长计时。锁屏或暂停记录可以立即结束当前时段。

**读书时不碰鼠标。** 短暂空闲后回到同一份学习资料，Chronicle 可能把这段时间算作阅读。可以在「时长怎么算？」里关闭这项估算。

**在电脑以外做的事。** 用「补记时间」记下来，和笔记一起在「待复盘」里整理。「时间概览」只统计这台 Mac 保留的自动记录。没有记录的时段会留白。

**一周的起点。** 概览和周报素材跟随 Mac 设置。「导出」里的每周总结固定从周一到周日。对照时先看两份预览的起止日期。

</details>

## 安装和数据

支持 macOS 14 及以上，兼容 Apple 芯片和 Intel。从[发布页](https://github.com/0boluan0/Chronicle/releases/latest)下载 DMG 和配套的 `.sha256` 文件。在这两个文件所在的文件夹里运行以下命令，核对下载内容。

```sh
shasum -a 256 -c Chronicle-v1.2.2.dmg.sha256
```

校验值只能确认文件与发布版本一致。请留意上方的安装提醒。升级前先备份历史记录、退出 Chronicle，再将磁盘映像里的应用拖到「应用程序」。

Chronicle 不截屏、不记录按键内容、不索引文档，也不会上传活动历史。本机数据库使用 SQLCipher 加密，密钥保存在钥匙串里。换 Mac 前，在「设置 → 隐私」中创建并验证便携式档案，单独保管口令。导出的 Markdown 和 CSV 是普通文件，请留意保存位置。

[备份与恢复](docs/data-safety.md) · [升级指南](docs/migrations-and-upgrades.md) · [开发与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE) · [第三方声明](Chronicle/Resources/ThirdPartyNotices.md)
